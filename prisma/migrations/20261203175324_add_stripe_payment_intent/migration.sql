/*
  Warnings:

  - A unique constraint covering the columns `[stripePaymentIntentID]` on the table `Order` will be added. If there are existing duplicate values, this will fail.

*/
-- AlterTable
ALTER TABLE "Order" ADD COLUMN     "stripePaymentIntentID" TEXT;

-- CreateIndex
CREATE UNIQUE INDEX "Order_stripePaymentIntentID_key" ON "Order"("stripePaymentIntentID");
