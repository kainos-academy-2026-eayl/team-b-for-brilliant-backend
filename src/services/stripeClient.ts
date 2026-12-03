import Stripe from 'stripe';
import { HttpError } from '../errors/httpError';

let client: Stripe | undefined;

// Created on first use so the app (and CI's docker compose job) can still start without a key
export function getStripe(): Stripe {
  if (client) return client;

  const key = process.env.STRIPE_SECRET_KEY;
  if (!key) {
    throw new HttpError(503, 'Payments are not configured');
  }
  if (process.env.STRIPE_ALLOW_LIVE_KEYS !== 'true' && !key.startsWith('sk_test_')) {
    throw new Error('Refusing to use a non-sandbox Stripe key in this environment');
  }

  client = new Stripe(key);
  return client;
}
