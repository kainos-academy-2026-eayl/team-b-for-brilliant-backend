import { HttpError } from '../errors/httpError';
import { getStripe } from './stripeClient';

export interface StartedPayment {
  paymentIntentID: string;
  clientSecret: string;
}

export async function startPayment(
  orderID: string,
  customerID: string,
  totalPence: number,
): Promise<StartedPayment> {
  const intent = await getStripe().paymentIntents.create(
    {
      amount: totalPence,
      currency: 'gbp',
      automatic_payment_methods: { enabled: true },
      metadata: { orderID, customerID },
    },
    // A retried request for the same order returns the same PaymentIntent instead of a second charge
    { idempotencyKey: `order-${orderID}` },
  );

  if (!intent.client_secret) {
    throw new HttpError(502, 'Payment could not be started');
  }

  return { paymentIntentID: intent.id, clientSecret: intent.client_secret };
}
