import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const summaryScript = fileURLToPath(new URL('./test-summary.mjs', import.meta.url));
const reporter = fileURLToPath(new URL('./test-count-reporter.mjs', import.meta.url));
const prSummary = fileURLToPath(new URL('./pr-summary.sh', import.meta.url));

function temporaryDirectory(context) {
  const dir = mkdtempSync(join(tmpdir(), 'test-summary-'));
  context.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}

function runSummary(dir, totals = '') {
  return spawnSync(process.execPath, [summaryScript, dir], {
    encoding: 'utf8',
    env: { ...process.env, PLAYWRIGHT_TOTALS: totals },
  });
}

test('summarizes test counts and coverage delta', (context) => {
  const dir = temporaryDirectory(context);
  writeFileSync(
    join(dir, 'backend-tests.json'),
    JSON.stringify({
      passed: 3,
      failed: 1,
      skipped: 2,
      cancelled: 1,
      todo: 0,
    }),
  );
  for (const [name, covered] of [
    ['coverage-current', 8],
    ['coverage-base', 7],
  ]) {
    mkdirSync(join(dir, name));
    writeFileSync(
      join(dir, name, 'coverage-summary.json'),
      JSON.stringify({
        total: { lines: { total: 10, covered } },
      }),
    );
  }
  const result = runSummary(
    dir,
    JSON.stringify({
      passed: 4,
      failed: 1,
      skipped: 2,
      flaky: 1,
      errors: 0,
    }),
  );
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /\| Backend \| 3 \| 1 \| 2 \|/);
  assert.match(result.stdout, /\| Playwright \| 4 \| 1 \| 2 \|/);
  assert.match(result.stdout, /80\.00%/);
  assert.match(result.stdout, /\+10\.00 percentage points/);
  assert.match(result.stdout, /Backend cancelled: 1/);
});

test('marks missing reports unavailable', (context) => {
  const result = runSummary(temporaryDirectory(context));
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /\| Backend \| Unavailable \| Unavailable \| Unavailable \|/);
  assert.match(result.stdout, /\| Playwright \| Unavailable \| Unavailable \| Unavailable \|/);
  assert.match(result.stdout, /Base coverage or delta: unavailable/);
});

test('rejects invalid counts and coverage', (context) => {
  const dir = temporaryDirectory(context);
  const invalidCounts = runSummary(dir, '{"passed":-1}');
  assert.notEqual(invalidCounts.status, 0);
  assert.match(invalidCounts.stderr, /Invalid Playwright test totals/);
  mkdirSync(join(dir, 'coverage-current'));
  writeFileSync(
    join(dir, 'coverage-current', 'coverage-summary.json'),
    JSON.stringify({
      total: { lines: { total: 10, covered: 11 } },
    }),
  );
  const invalidCoverage = runSummary(dir);
  assert.notEqual(invalidCoverage.status, 0);
  assert.match(invalidCoverage.stderr, /Invalid line coverage/);
});

test('reporter records aggregate totals including failures and skips', (context) => {
  const dir = temporaryDirectory(context);
  const fixture = join(dir, 'fixture.test.mjs');
  writeFileSync(
    fixture,
    `
    import { test } from 'node:test';
    test('pass', () => {});
    test('skip', { skip: true }, () => {});
    test('fail', () => { throw new Error('expected failure'); });
  `,
  );
  const env = { ...process.env, NODE_OPTIONS: '' };
  delete env.NODE_TEST_CONTEXT;
  const result = spawnSync(process.execPath, ['--test', `--test-reporter=${reporter}`, fixture], {
    encoding: 'utf8',
    env,
  });
  assert.equal(result.status, 1, result.stderr);
  const counts = JSON.parse(result.stdout);
  assert.equal(counts.passed, 1);
  assert.equal(counts.failed, 1);
  assert.equal(counts.skipped, 1);
  assert.equal(counts.cancelled, 0);
});

test('PR comment keeps test results when scan sources update', (context) => {
  const dir = temporaryDirectory(context);
  const ciResults = join(dir, 'ci');
  const zap = join(dir, 'zap');
  mkdirSync(ciResults);
  mkdirSync(zap);
  writeFileSync(
    join(ciResults, 'scanner.json'),
    JSON.stringify({ id: 'ci', name: 'CI scanner', status: 'pass', findingsKnown: false }),
  );
  writeFileSync(
    join(ciResults, 'tests.json'),
    JSON.stringify({
      kind: 'test-summary',
      markdown: '## Test and coverage summary\n\n| Playwright | 4 | 1 | 2 |',
    }),
  );
  writeFileSync(
    join(zap, 'scanner.json'),
    JSON.stringify({ id: 'zap', name: 'ZAP scanner', status: 'pass', findingsKnown: false }),
  );
  const first = join(dir, 'first.md');
  const second = join(dir, 'second.md');
  const third = join(dir, 'third.md');
  const fourth = join(dir, 'fourth.md');
  function render(existing, results, source, output) {
    const result = spawnSync('bash', [prSummary, 'render', existing, results, source, output], {
      encoding: 'utf8',
    });
    assert.equal(result.status, 0, result.stderr);
    return readFileSync(output, 'utf8');
  }
  const pending = render('-', zap, 'zap', first);
  assert.match(pending, /CI pipeline is still running/);
  const withCi = render(first, ciResults, 'ci', second);
  assert.doesNotMatch(withCi, /CI pipeline is still running/);
  const withZap = render(second, zap, 'zap', third);
  assert.match(withZap, /CI scanner/);
  assert.match(withZap, /ZAP scanner/);
  assert.match(withZap, /\| Playwright \| 4 \| 1 \| 2 \|/);
  assert.match(withZap, /All scans passed/);

  writeFileSync(
    join(ciResults, 'tests.json'),
    JSON.stringify({
      kind: 'test-summary',
      markdown: 'Test and coverage results are unavailable.',
    }),
  );
  const updated = render(third, ciResults, 'ci', fourth);
  assert.match(updated, /Test and coverage results are unavailable/);
  assert.doesNotMatch(updated, /\| Playwright \| 4 \| 1 \| 2 \|/);
  assert.match(updated, /ZAP scanner/);

  rmSync(join(ciResults, 'scanner.json'));
  const testsOnly = render('-', ciResults, 'ci', first);
  assert.match(testsOnly, /CI pipeline is still running/);
});
