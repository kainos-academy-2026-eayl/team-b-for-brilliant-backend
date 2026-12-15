import { json, type Request, type Response, Router } from 'express';
import rateLimit from 'express-rate-limit';
import { z } from 'zod';
import {
  type UniqueEmailResult,
  uniqueEmail,
  type VerifyCredentialsResult,
  verifyCredentials,
} from '../services/auth';
import { createSession, endSession, getAuthenticatedUserForToken } from '../services/sessions';

const rateLimitDisabled = () => process.env.RATE_LIMIT_DISABLED === 'true';

const authLimiter = rateLimit({
  windowMs: 15 * 60 * 1000, // 15 minutes
  limit: 10,
  standardHeaders: 'draft-7',
  legacyHeaders: false,
  message: { message: 'Too many requests, please try again later.', error: 'Too many requests' },
  skip: rateLimitDisabled,
});

const uniqueEmailLimiter = rateLimit({
  windowMs: 15 * 60 * 1000, // 15 minutes
  limit: 30,
  standardHeaders: 'draft-7',
  legacyHeaders: false,
  message: { message: 'Too many requests, please try again later.', error: 'Too many requests' },
  skip: rateLimitDisabled,
});

const verifyBodySchema = z.object({
  email: z.string().min(1),
  password: z.string().min(1),
});

const emailBodySchema = z.object({
  email: z.string().min(1),
});

export const authServices = {
  verifyCredentials: (email: string, password: string) => verifyCredentials(email, password),
  uniqueEmail: (email: string) => uniqueEmail(email),
};

export function createAuthRouter(
  services: {
    verifyCredentials: (email: string, password: string) => Promise<VerifyCredentialsResult>;
    uniqueEmail: (email: string) => Promise<UniqueEmailResult>;
  } = authServices,
): Router {
  const router = Router();
  router.use(json());
  router.use((_req, res, next) => {
    res.set('Cache-Control', 'no-store');
    next();
  });

  router.get('/session', (req, res) => {
    res.set('Cache-Control', 'no-store');
    const header = req.header('authorization') ?? '';
    const token = header.startsWith('Bearer ') ? header.slice(7).trim() : '';
    const user = token ? getAuthenticatedUserForToken(token) : null;
    if (!user) {
      res.status(401).json({ error: 'Login required' });
      return;
    }
    res.json({ customerId: user.customerID, accessLevel: user.accessLevel });
  });

  router.post('/logout', (req, res) => {
    res.set('Cache-Control', 'no-store');
    const header = req.header('authorization') ?? '';
    const token = header.startsWith('Bearer ') ? header.slice(7).trim() : '';
    if (token) endSession(token);
    res.status(204).end();
  });

  router.post('/verify', authLimiter, async (req: Request, res: Response) => {
    const body = verifyBodySchema.safeParse(req.body);
    if (!body.success) {
      res.status(400).json({
        message: 'email and password are required',
        error: 'email and password are required',
      });
      return;
    }

    const result = await services.verifyCredentials(body.data.email, body.data.password);

    switch (result.status) {
      case 'not_found':
        res.status(404).json({
          message: 'Customer not found',
          error: 'Customer not found',
        });
        return;
      case 'invalid':
        res.status(401).json({
          message: 'Invalid credentials',
          error: 'Invalid credentials',
        });
        return;
      case 'valid':
        res.json({
          message: 'Login successful',
          customerId: result.customerId,
          accessLevel: result.accessLevel,
          accessToken: createSession(result.customerId, Date.now(), result.accessLevel),
        });
    }
  });

  router.post('/unique-email', uniqueEmailLimiter, async (req: Request, res: Response) => {
    const body = emailBodySchema.safeParse(req.body);
    if (!body.success) {
      res.status(400).json({ error: 'email is required' });
      return;
    }

    const result = await services.uniqueEmail(body.data.email);

    if (result.unique) {
      res.json({ unique: true });
    } else {
      res.json({ unique: false });
    }
  });

  return router;
}
