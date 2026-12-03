export async function markOrderPaid(
  paymentIntentID: string,
  cardLast4: string | null,
): Promise<void> {
  const { prisma } = await import('../prismaClient');

  // Stripe can send the same event more than once; only a PENDING order is changed
  await prisma.order.updateMany({
    where: { stripePaymentIntentID: paymentIntentID, paymentStatus: 'PENDING' },
    data: { paymentStatus: 'PAID', cardLast4 },
  });
}

export async function cancelPendingOrder(paymentIntentID: string): Promise<void> {
  const { prisma } = await import('../prismaClient');

  await prisma.$transaction(async (transaction) => {
    const order = await transaction.order.findUnique({
      where: { stripePaymentIntentID: paymentIntentID },
      include: { orderItems: true },
    });
    if (!order) return;

    const cancelled = await transaction.order.updateMany({
      where: { orderID: order.orderID, paymentStatus: 'PENDING' },
      data: { paymentStatus: 'CANCELLED' },
    });
    // Already paid or already cancelled: don't restock twice
    if (cancelled.count === 0) return;

    for (const item of order.orderItems) {
      await transaction.product.update({
        where: { productID: item.productID },
        data: { quantity: { increment: item.quantity } },
      });
    }
  });
}
