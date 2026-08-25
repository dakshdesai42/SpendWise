#!/usr/bin/env python3
"""Create the App Review demo account and seed it with realistic data.

Uses the Firebase Auth REST API to create the user, then the Firestore REST
API (authenticated as that user, so security rules apply) to write:
  - users/{uid} profile doc
  - users/{uid}/expenses/*  (May + June 2026)
  - users/{uid}/budgets/2026-06
  - users/{uid}/monthlySummaries/{month}
  - users/{uid}/goals/*
"""
import json
import sys
import urllib.request
from datetime import datetime, timezone

import os

# The Firebase Web API key is NOT a secret — it ships in every client build —
# so it stays inline. The demo password IS a credential and must never live in
# source control. Provide it (and optionally the email) via the environment:
#
#   DEMO_PASSWORD='<new-strong-password>' python3 scripts/seed_demo.py
#
# Rotate the old committed password (ReviewWise#2026) in Firebase Auth now that
# it has been exposed in git history.
API_KEY = "AIzaSyBQSzwX91z0sjAliefahpzcGXOBpyC_bKI"
PROJECT = "spendwise-5f4ed"
EMAIL = os.environ.get("DEMO_EMAIL", "demo.review@spendwise42.app")
PASSWORD = os.environ.get("DEMO_PASSWORD")
if not PASSWORD:
    raise SystemExit(
        "Set DEMO_PASSWORD in the environment before running (the password is "
        "no longer stored in this script)."
    )
DISPLAY_NAME = "Demo Reviewer"
RATE = 86.0  # USD -> INR

def post(url, payload, token=None, method="POST"):
    req = urllib.request.Request(url, data=json.dumps(payload).encode(), method=method)
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return json.loads(r.read())
    except urllib.error.HTTPError as e:
        body = e.read().decode()
        raise SystemExit(f"HTTP {e.code} for {url}\n{body}")

# ---------- 1. create (or sign into) the auth account ----------
auth_base = "https://identitytoolkit.googleapis.com/v1"
try:
    res = post(f"{auth_base}/accounts:signUp?key={API_KEY}",
               {"email": EMAIL, "password": PASSWORD, "returnSecureToken": True})
    print("Created new auth account")
except SystemExit as e:
    if "EMAIL_EXISTS" in str(e):
        res = post(f"{auth_base}/accounts:signInWithPassword?key={API_KEY}",
                   {"email": EMAIL, "password": PASSWORD, "returnSecureToken": True})
        print("Account already existed; signed in")
    else:
        raise
TOKEN, UID = res["idToken"], res["localId"]
post(f"{auth_base}/accounts:update?key={API_KEY}",
     {"idToken": TOKEN, "displayName": DISPLAY_NAME, "returnSecureToken": False})
print(f"uid = {UID}")

# ---------- Firestore REST helpers ----------
FS = f"https://firestore.googleapis.com/v1/projects/{PROJECT}/databases/(default)/documents"

def fv(v):
    if isinstance(v, bool):  return {"booleanValue": v}
    if v is None:            return {"nullValue": None}
    if isinstance(v, int):   return {"integerValue": str(v)}
    if isinstance(v, float): return {"doubleValue": v}
    if isinstance(v, datetime): return {"timestampValue": v.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}
    if isinstance(v, list):  return {"arrayValue": {"values": [fv(x) for x in v]}}
    if isinstance(v, dict):  return {"mapValue": {"fields": {k: fv(x) for k, x in v.items()}}}
    return {"stringValue": str(v)}

def add_doc(path, data):
    post(f"{FS}/{path}", {"fields": {k: fv(v) for k, v in data.items()}}, TOKEN)

def set_doc(path, doc_id, data):
    url = f"{FS}/{path}/{doc_id}"
    req = urllib.request.Request(url + "?currentDocument.exists=false",
                                 data=json.dumps({"fields": {k: fv(v) for k, v in data.items()}}).encode(),
                                 method="PATCH")
    req.add_header("Content-Type", "application/json")
    req.add_header("Authorization", f"Bearer {TOKEN}")
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            r.read()
    except urllib.error.HTTPError as e:
        if e.code == 409:  # already exists -> overwrite
            req2 = urllib.request.Request(url, data=json.dumps({"fields": {k: fv(v) for k, v in data.items()}}).encode(), method="PATCH")
            req2.add_header("Content-Type", "application/json")
            req2.add_header("Authorization", f"Bearer {TOKEN}")
            urllib.request.urlopen(req2, timeout=30).read()
        else:
            raise SystemExit(f"HTTP {e.code} {url}\n{e.read().decode()}")

now = datetime(2026, 6, 10, 12, 0, tzinfo=timezone.utc)

# ---------- 2. profile ----------
set_doc("users", UID, {
    "uid": UID, "email": EMAIL, "displayName": DISPLAY_NAME,
    "homeCurrency": "INR", "hostCurrency": "USD",
    "currentStreak": 4, "longestStreak": 9,
    "achievements": ["first_expense", "week_streak"],
    "hasSeenOnboarding": True,
    "createdAt": datetime(2026, 5, 1, 10, 0, tzinfo=timezone.utc),
    "updatedAt": now,
})
print("profile written")

# ---------- 3. expenses ----------
def d(month, day, hour=13):
    return datetime(2026, month, day, hour, 0, tzinfo=timezone.utc)

# (amount, category, note/merchant, month, day, type)
ROWS = [
    # June 2026 (current month)
    (6.50,   "food",          "Starbucks",                6, 10, "expense"),
    (14.20,  "food",          "Chipotle",                 6, 9,  "expense"),
    (23.40,  "transport",     "Uber",                     6, 9,  "expense"),
    (68.75,  "food",          "Trader Joe's groceries",   6, 8,  "expense"),
    (15.49,  "entertainment", "Netflix",                  6, 7,  "expense"),
    (42.00,  "health",        "CVS Pharmacy",             6, 7,  "expense"),
    (11.99,  "entertainment", "Spotify Premium",          6, 6,  "expense"),
    (850.00, "rent",          "June rent - shared apt",   6, 5,  "expense"),
    (9.80,   "food",          "Qdoba",                    6, 4,  "expense"),
    (31.60,  "transport",     "Shell gas",                6, 3,  "expense"),
    (54.99,  "shopping",      "Amazon - desk lamp",       6, 2,  "expense"),
    (88.00,  "education",     "Pearson textbook rental",  6, 1,  "expense"),
    (1200.00,"salary",        "Campus job paycheck",      6, 1,  "income"),
    # May 2026 (last month)
    (820.00, "rent",          "May rent - shared apt",    5, 5,  "expense"),
    (72.30,  "food",          "Costco groceries",         5, 6,  "expense"),
    (18.50,  "food",          "Panda Express",            5, 8,  "expense"),
    (26.80,  "transport",     "Lyft to airport",          5, 10, "expense"),
    (15.49,  "entertainment", "Netflix",                  5, 7,  "expense"),
    (11.99,  "entertainment", "Spotify Premium",          5, 6,  "expense"),
    (95.00,  "shopping",      "Target home supplies",     5, 12, "expense"),
    (38.40,  "food",          "H Mart groceries",         5, 15, "expense"),
    (12.75,  "food",          "Chick-fil-A",              5, 17, "expense"),
    (29.99,  "health",        "Walgreens",                5, 19, "expense"),
    (45.00,  "education",     "Chegg + course materials", 5, 20, "expense"),
    (22.10,  "transport",     "Uber",                     5, 23, "expense"),
    (64.20,  "food",          "Safeway groceries",        5, 26, "expense"),
    (16.99,  "entertainment", "AMC movie night",          5, 29, "expense"),
    (1200.00,"salary",        "Campus job paycheck",      5, 1,  "income"),
]
for amount, cat, note, month, day, typ in ROWS:
    add_doc(f"users/{UID}/expenses", {
        "amount": amount,
        "amountHome": round(amount * RATE, 2),
        "exchangeRate": RATE,
        "category": cat,
        "note": note,
        "date": d(month, day),
        "month": f"2026-{month:02d}",
        "type": typ,
        "isRecurring": False,
        "frequency": None,
        "recurringId": None,
        "recurringOccurrenceKey": None,
        "createdAt": d(month, day, 14),
    })
print(f"{len(ROWS)} expenses written")

# ---------- 4. budget + summaries + goal ----------
set_doc(f"users/{UID}/budgets", "2026-06", {
    "month": "2026-06", "overall": 1600.0,
    "categories": {"food": 350.0, "transport": 120.0, "rent": 900.0,
                   "entertainment": 60.0, "shopping": 100.0},
    "currency": "USD", "createdAt": now,
})

for mkey, mnum in (("2026-06", 6), ("2026-05", 5)):
    spend = [r for r in ROWS if r[3] == mnum and r[5] == "expense"]
    totals = {}
    for amount, cat, *_ in spend:
        totals[cat] = round(totals.get(cat, 0) + amount, 2)
    set_doc(f"users/{UID}/monthlySummaries", mkey, {
        "totalSpent": round(sum(r[0] for r in spend), 2),
        "totalSpentHome": round(sum(r[0] for r in spend) * RATE, 2),
        "categoryTotals": totals,
        "transactionCount": len(spend),
        "updatedAt": now,
    })

add_doc(f"users/{UID}/goals", {
    "title": "Spring break trip", "targetAmount": 600.0,
    "currentSaved": 220.0, "targetDate": datetime(2027, 3, 1, tzinfo=timezone.utc),
    "isActive": True,
})
print("budget, summaries, goal written")
print("\nDEMO ACCOUNT READY")
print(f"  email:    {EMAIL}")
print(f"  password: {PASSWORD}")
