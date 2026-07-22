import express from 'express';
import cors from 'cors';
import { authMiddleware } from './middleware/auth';
import { errorHandler } from './middleware/errorHandler';
import { notificationsRouter } from './routes/notifications';
import { plaidRouter } from './routes/plaid';
import { splitRouter } from './routes/split';
import { supportRouter } from './routes/support';

const app = express();

app.use(cors({ origin: true }));
// Bound every body: an unauthenticated route must not accept megabytes.
app.use(express.json({ limit: '50kb' }));
// AUTH FIRST. /support was mounted before authMiddleware, so anyone on the
// internet could hit it unauthenticated and unthrottled — a free spam relay
// and cost sink. Support requests come from the signed-in app; require the
// same token as everything else.
app.use(authMiddleware);
app.use('/support', supportRouter);
app.use('/notifications', notificationsRouter);
app.use('/plaid', plaidRouter);
app.use('/split', splitRouter);
app.use(errorHandler);

export default app;
