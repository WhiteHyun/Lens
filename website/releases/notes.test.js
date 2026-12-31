import { test } from 'node:test';
import assert from 'node:assert/strict';
import { RELEASES, compareVersions, publishedReleases } from './notes.js';

const isDay = (date) => {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date ?? '')) return false;
  const day = new Date(`${date}T00:00:00Z`);
  return !Number.isNaN(day.getTime()) && day.toISOString().slice(0, 10) === date;
};

test('versions compare by their numbers', () => {
  assert.ok(compareVersions('1.10.0', '1.9.2') > 0);
  assert.ok(compareVersions('1.10', '1.9') > 0);
  assert.equal(compareVersions('1.6', '1.6.0'), 0);
  assert.ok(compareVersions('1.5.0', '1.5.1') < 0);
});

test('one entry per minor version, newest first', () => {
  for (const { version } of RELEASES) assert.match(version, /^\d+\.\d+$/);
  for (let i = 1; i < RELEASES.length; i += 1) {
    assert.ok(
      compareVersions(RELEASES[i - 1].version, RELEASES[i].version) > 0,
      `${RELEASES[i - 1].version} should come before ${RELEASES[i].version}`,
    );
  }
});

test('each minor lists its releases oldest first, each with the day it shipped', () => {
  let newer = null;
  for (const { version, releases } of RELEASES) {
    assert.ok(releases?.length > 0, `${version} needs a release`);
    for (const [i, build] of releases.entries()) {
      assert.match(build.version, /^\d+\.\d+\.\d+$/, version);
      assert.ok(build.version.startsWith(`${version}.`), `${build.version} isn't part of ${version}`);
      assert.ok(isDay(build.date), `${build.version} needs the day it shipped`);
      if (i > 0) {
        const before = releases[i - 1];
        assert.ok(compareVersions(before.version, build.version) < 0, `${before.version} should come before ${build.version}`);
        assert.ok(before.date <= build.date, `${build.version} can't ship before ${before.version}`);
      }
    }
    if (newer) assert.ok(newer.releases[0].date >= releases[releases.length - 1].date, newer.version);
    newer = { version, releases };
  }
});

test('every entry reads in English and Korean', () => {
  for (const { version, headline, summary, changes } of RELEASES) {
    for (const lang of ['en', 'ko']) {
      assert.ok(headline?.[lang]?.trim(), `${version} ${lang} headline`);
      assert.ok(summary?.[lang]?.trim(), `${version} ${lang} summary`);
    }
    assert.ok(changes.length >= 3 && changes.length <= 6, `${version} has ${changes.length} changes, not three to six`);
    for (const change of changes) {
      for (const lang of ['en', 'ko']) {
        const title = change[lang]?.title ?? '';
        assert.ok(title.trim(), `${version} ${lang} title`);
        assert.ok(!/[<>]/.test(title), `${version} ${lang} title has markup: ${title}`);
        assert.equal(typeof change[lang].text, 'string', `${version} ${lang} text`);
      }
    }
  }
});

test('the page shows every minor version', () => {
  const shown = publishedReleases().map((r) => r.version);
  assert.equal(shown.length, RELEASES.length);
  for (const { version } of RELEASES) assert.ok(shown.includes(version), version);
});

test('the page lists versions newest first, whatever the file order', () => {
  const shuffled = [{ version: '1.9' }, { version: '1.10' }, { version: '1.0' }];
  assert.deepEqual(publishedReleases(shuffled).map((r) => r.version), ['1.10', '1.9', '1.0']);
});
