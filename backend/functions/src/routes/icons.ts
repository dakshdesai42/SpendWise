import { Router } from 'express';

// MARK: - Merchant icon proxy
//
// WHY THIS EXISTS.
//
// The app showed brand logos by having each DEVICE fetch
// `https://www.google.com/s2/favicons?domain=<brand>` directly. The merchant
// text never left the phone — the client only ever asks for a curated brand
// domain — but the request itself still told Google, tied to that user's IP,
// which brands this person transacts with and roughly when they opened the
// app. For a personal-finance app that is a meaningful inference channel, and
// the Settings copy called it "anonymous", which it was not.
//
// Routing through here replaces N user IPs with one server IP. Google sees
// "SpendWise asked for netflix.com"; it no longer sees which user, from where,
// or how often.
//
// SSRF: THE UPSTREAM IS FIXED.
//
// The obvious way to write this — take a URL and fetch it — would be an open
// proxy. Instead the protocol and host are hardcoded and the caller's input
// is only ever a `domain` QUERY PARAMETER on that fixed URL, validated as a
// hostname first. There is no input that can redirect the fetch somewhere
// else, and redirects from the upstream are not followed.

export const iconsRouter = Router();

/// Conservative hostname shape: labels of alphanumerics and hyphens joined by
/// dots, with a plausible TLD. No scheme, no port, no path, no userinfo, no
/// credentials — none of which a favicon lookup needs, and all of which are
/// how a proxy turns into an SSRF primitive.
const DOMAIN = /^(?=.{4,253}$)([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,24}$/;

/// Favicons are effectively immutable and are shared by every user, so they
/// are cached hard at the CDN. `s-maxage` keeps them at the edge for a week
/// and `stale-while-revalidate` means a refresh never blocks a render.
const CACHE_CONTROL = 'public, max-age=86400, s-maxage=604800, stale-while-revalidate=604800';

const UPSTREAM_TIMEOUT_MS = 4000;

iconsRouter.get('/', async (req, res, next) => {
  try {
    const raw = typeof req.query.domain === 'string' ? req.query.domain : '';
    const domain = raw.trim().toLowerCase();

    if (!DOMAIN.test(domain)) {
      res.status(400).json({ error: 'invalid_domain' });
      return;
    }

    const size = Math.min(Math.max(Number(req.query.sz) || 128, 16), 256);

    // Fixed protocol, fixed host. `domain` is a query value on Google's URL,
    // never part of ours — so no input here can change where we connect.
    const upstream = new URL('https://www.google.com/s2/favicons');
    upstream.searchParams.set('domain', domain);
    upstream.searchParams.set('sz', String(size));

    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), UPSTREAM_TIMEOUT_MS);
    let response: Response;
    try {
      response = await fetch(upstream, {
        signal: controller.signal,
        // Do not chase a redirect to somewhere we did not choose.
        redirect: 'error',
      });
    } finally {
      clearTimeout(timer);
    }

    if (!response.ok) {
      // The client already falls back to the category icon, so a miss is a
      // normal outcome rather than an error worth surfacing.
      res.status(404).end();
      return;
    }

    const contentType = response.headers.get('content-type') ?? '';
    if (!contentType.startsWith('image/')) {
      res.status(404).end();
      return;
    }

    const body = Buffer.from(await response.arrayBuffer());
    res.setHeader('Content-Type', contentType);
    res.setHeader('Cache-Control', CACHE_CONTROL);
    res.status(200).end(body);
  } catch (error) {
    // An aborted or refused upstream is a miss, not a server fault: the app
    // draws its category icon and nothing looks broken.
    if (error instanceof Error && (error.name === 'AbortError' || error.name === 'TypeError')) {
      res.status(404).end();
      return;
    }
    next(error);
  }
});
