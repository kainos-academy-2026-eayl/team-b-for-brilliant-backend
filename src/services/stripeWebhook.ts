import type Stripe from 'stripe';
import { cancelPendingOrder, markOrderPaid } from '../repositories/stripePayments';
import { getStripe } from './stripeClient';

export async function handleStripeEvent(event: Stripe.Event): Promise<void> {
  switch (event.type) {
    case 'payment_intent.succeeded': {
      // The event doesn't include card details, so fetch the intent with its payment method
      const intent = await getStripe().paymentIntents.retrieve(event.data.object.id, {
        expand: ['payment_method'],
      });
      const paymentMethod = intent.payment_method;
      const last4 = typeof paymentMethod === 'object' ? (paymentMethod?.card?.last4 ?? null) : null;
      await markOrderPaid(intent.id, last4);
      return;
    }
    case 'payment_intent.canceled':
      await cancelPendingOrder(event.data.object.id);
      return;
    default:
      // payment_failed and anything else: the order stays PENDING so the customer can retry
      return;
  }
}
