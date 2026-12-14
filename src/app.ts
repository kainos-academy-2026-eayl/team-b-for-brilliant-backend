import { STATUS_CODES } from 'node:http';
import { resolve } from 'node:path';
import cors from 'cors';
import express, {
  type ErrorRequestHandler,
  type Express,
  type Request,
  type RequestHandler,
  type Response,
} from 'express';
import { createAccountDetailsRouter } from './controllers/accountDetails';
import { authServices, createAuthRouter } from './controllers/auth';
import { basketRouter } from './controllers/basket';
import { bookingsRouter } from './controllers/bookings';
import { checkoutRouter } from './controllers/checkout';
import { createDiscountsRouter, discountServices } from './controllers/discounts';
import { ordersRouter } from './controllers/orders';
import { createProductEditorRouter, productEditorServices } from './controllers/productEditor';
import { createProductsRouter, productPriceServices } from './controllers/products';
import { profileRouter } from './controllers/profile';
import { registrationRouter } from './controllers/registration';
import type { ProductDto } from './dtos/product';
import { authenticateCustomer } from './middleware/authenticateCustomer';
import { requireAdmin } from './middleware/requireAdmin';
import { getProduct, getProducts } from './services/products';

export function createApp(
  fetchProducts: () => Promise<ProductDto[]> = getProducts,
  prices = productPriceServices,
  auth = authServices,
  fetchProduct: (productID: string) => Promise<ProductDto | null> = getProduct,
  authenticate: RequestHandler = authenticateCustomer,
  discounts = discountServices,
  adminOnly: RequestHandler = requireAdmin,
  editor = productEditorServices,
): Express {
  const app = express();
  app.disable('x-powered-by');
  app.use((_req, res, next) => {
    res.setHeader('X-Content-Type-Options', 'nosniff');
    next();
  });

  app.use((_req, res, next) => {
    res.set(
      'Content-Security-Policy',
      "default-src 'none'; frame-ancestors 'none'; form-action 'none'; base-uri 'none'",
    );
    res.set('X-Content-Type-Options', 'nosniff');
    next();
  });

  // Temporary local-development switch: lets GET /discounts be viewed without logging in.
  // Ignored in production and never applies to deletes.
  const adminOrOpenDiscountReads: RequestHandler = (req, res, next) => {
    const openReads =
      process.env.ALLOW_ANONYMOUS_DISCOUNT_READS === 'true' &&
      process.env.NODE_ENV !== 'production';
    if (openReads && req.method === 'GET') {
      next();
      return;
    }
    return adminOnly(req, res, next);
  };

  app.use('/admin/products', authenticate, adminOnly, createProductEditorRouter(editor));
  app.use(express.json());
  app.use(cors({ origin: process.env.FRONTEND_URL ?? 'http://localhost:8000' }));
  app.use('/api/v1/auth', registrationRouter);
  app.use('/images', express.static(resolve('public/images'), { index: false }));

  app.get('/health', (_req: Request, res: Response) => {
    res.json({ status: 'ok', uptime: process.uptime() });
  });

  app.use('/auth', createAuthRouter(auth));
  app.use('/account', authenticate, createAccountDetailsRouter());
  app.use('/bookings', bookingsRouter);
  app.use('/products', createProductsRouter(fetchProducts, prices, fetchProduct));
  app.use('/basket', authenticate, basketRouter);
  app.use('/checkout', authenticate, checkoutRouter);
  app.use('/profile', authenticate, profileRouter);
  app.use('/orders', authenticate, ordersRouter);
  app.use('/discounts', authenticate, createDiscountsRouter(discounts, adminOrOpenDiscountReads));

  app.use((_req, res) => {
    res.status(404).json({ error: 'Not Found' });
  });

  const errorHandler: ErrorRequestHandler = (error: unknown, _req, res, next) => {
    if (res.headersSent) {
      next(error);
      return;
    }

    let status = res.statusCode;
    if (typeof error === 'object' && error !== null) {
      if (
        'status' in error &&
        typeof error.status === 'number' &&
        Number.isInteger(error.status) &&
        error.status >= 400 &&
        error.status < 600
      ) {
        status = error.status;
      } else if (
        'statusCode' in error &&
        typeof error.statusCode === 'number' &&
        Number.isInteger(error.statusCode) &&
        error.statusCode >= 400 &&
        error.statusCode < 600
      ) {
        status = error.statusCode;
      }
    }
    if (!Number.isInteger(status) || status < 400 || status > 599) {
      status = 500;
    }
    if (status >= 500) {
      console.error('Unhandled request error', error);
    }
    res.status(status).json({ error: STATUS_CODES[status] ?? 'Request failed' });
  };
  app.use(errorHandler);
  return app;
}
