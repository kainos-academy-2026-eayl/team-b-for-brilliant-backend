import assert from 'node:assert/strict';
import { test } from 'node:test';
import request from 'supertest';
import { createApp } from '../src/app';

function assertRestrictedCsp(header: string | undefined) {
  assert.ok(header, 'Content-Security-Policy header is missing');
  for (const directive of ['default-src', 'frame-ancestors', 'form-action', 'base-uri']) {
    assert.ok(
      header.split(';').some((part) => part.trim() === `${directive} 'none'`),
      `${directive} must be restricted`,
    );
  }
}

test('security policy covers successful and missing routes', async () => {
  const app = createApp();
  for (const [path, status] of [
    ['/health', 200],
    ['/sitemap.xml', 404],
    ['/images/product-1.svg', 200],
  ] as const) {
    const response = await request(app).get(path).expect(status);
    assertRestrictedCsp(response.headers['content-security-policy']);
  }
});

test('security policy runs before the admin router', async () => {
  const app = createApp(undefined, undefined, undefined, undefined, (_req, res) => {
    res.status(401).end();
  });
  const response = await request(app).get('/admin/products').expect(401);
  assertRestrictedCsp(response.headers['content-security-policy']);
});

test('security policy covers malformed requests and unexpected errors', async () => {
  const app = createApp(async () => {
    throw new Error('private error details');
  });
  const malformed = await request(app)
    .post('/products')
    .set('Content-Type', 'application/json')
    .send('{')
    .expect(400);
  assertRestrictedCsp(malformed.headers['content-security-policy']);

  const failure = await request(app).get('/products').expect(500);
  assertRestrictedCsp(failure.headers['content-security-policy']);
  assert.doesNotMatch(failure.text, /private error details/);
});

test('responses set X-Content-Type-Options to nosniff', async () => {
  test('responses do not disclose the framework or allow MIME sniffing', async () => {
    const app = createApp();
    const responses = await Promise.all([
      request(app).get('/health').expect(200),
      request(app).get('/images/product-1.svg').expect(200),
      request(app).get('/admin/products').expect(401),
      request(app).get('/sitemap.xml').expect(404),
      request(app).get('/unknown').expect(404),
    ]);

    for (const response of responses) {
      assert.equal(response.headers['x-powered-by'], undefined);
      assert.equal(response.headers['x-content-type-options'], 'nosniff');
    }
  });

  test('GET /health returns the service status and uptime', async () => {
    const response = await request(createApp())
      .get('/health')
      .expect('Content-Type', /json/)
      .expect(200);

    assert.equal(response.body.status, 'ok');
    assert.equal(typeof response.body.uptime, 'number');
    assert.ok(response.body.uptime >= 0);
  });

  test('GET /bookings returns an empty bookings list', async () => {
    const response = await request(createApp())
      .get('/bookings')
      .expect('Content-Type', /json/)
      .expect(200);

    assert.deepEqual(response.body, { bookings: [] });
  });

  test('GET /unknown returns not found', async () => {
    await request(createApp()).get('/unknown').expect(404);
  });

  test('GET /images/product-1.svg serves the product image', async () => {
    const response = await request(createApp())
      .get('/images/product-1.svg')
      .expect('Content-Type', /image\/svg\+xml/)
      .expect(200);

    assert.ok(Buffer.isBuffer(response.body));
    const svg = response.body.toString('utf8');
    assert.match(svg, /<svg /);
    assert.match(svg, /<title id="title">Hyaluronic Acid Serum in a glass dropper bottle<\/title>/);
  });

  test('missing images and image directory listings return not found', async () => {
    const app = createApp();
    await request(app).get('/images/missing.svg').expect(404);
    await request(app).get('/images/').expect(404);
  });

  test('static images do not expose files outside the image directory', async () => {
    await request(createApp()).get('/images/%2e%2e%2f%2e%2e%2fpackage.json').expect(404);
  });
});
