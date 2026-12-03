import express, { type Request, type Response, Router } from 'express';
import type Stripe from 'stripe';
import { getStripe } from '../services/stripeClient';
import { handleStripeEvent } from '../services/stripeWebhook';

export const stripeWebhookRouter = Router();

// Stripe signs the exact bytes it sent, so this route needs the raw body rather than parsed JSON
stripeWebhookRouter.post(
  '/',
  express.raw({ type: 'application/json' }),
  async (req: Request, res: Response) => {
    const secret = process.env.STRIPE_WEBHOOK_SECRET;
    const signature = req.headers['stripe-signature'];

    if (!secret) {
      res.status(503).json({ error: 'Webhooks are not configured' });
      return;
    }
    if (typeof signature !== 'string') {
      res.status(400).json({ error: 'Missing Stripe signature' });
      return;
    }

    let event: Stripe.Event;
    try {
      event = getStripe().webhooks.constructEvent(req.body, signature, secret);
    } catch {
      res.status(400).json({ error: 'Invalid Stripe signature' });
      return;
    }

    try {
      await handleStripeEvent(event);
      res.json({ received: true });
    } catch (error) {
      // A non-2xx response makes Stripe retry the event later
      console.error('Stripe webhook failed', event.type, event.id, error);
      res.status(500).json({ error: 'Webhook handling failed' });
    }
  },
);
