import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import Ajv2020 from 'ajv/dist/2020.js';
import addFormats from 'ajv-formats';

const root = new URL('../../../', import.meta.url);
const schema = JSON.parse(readFileSync(new URL('schemas/benchmark-result.v1.schema.json', root), 'utf8'));
const docs = readFileSync(new URL('docs/benchmark-results.md', root), 'utf8');
const example = JSON.parse(docs.match(/```json\s+([\s\S]*?)```/)[1]);
const ajv = new Ajv2020();
addFormats(ajv);
const validate = ajv.compile(schema);

test('the documented benchmark snapshot validates unchanged', () => {
  assert.ok(validate(example), ajv.errorsText(validate.errors));
});

test('zero dedicated VRAM and failed checks are valid with fractional throughput', () => {
  const snapshot = structuredClone(example);
  snapshot.hardware.vram_gb = 0;
  snapshot.results[0].tokens_per_second = 0.5;
  snapshot.results[0].passed_quality_check = false;
  assert.ok(validate(snapshot), ajv.errorsText(validate.errors));
});

for (const [level, select] of Object.entries({
  snapshot: data => data,
  hardware: data => data.hardware,
  result: data => data.results[0],
})) {
  test(`${level} requires every documented field and rejects extras`, () => {
    for (const field of Object.keys(select(example))) {
      const snapshot = structuredClone(example);
      delete select(snapshot)[field];
      assert.equal(validate(snapshot), false, `missing ${field}`);
    }
    const snapshot = structuredClone(example);
    select(snapshot).session_id = 'unexpected';
    assert.equal(validate(snapshot), false);
  });
}

const wholeNumbers = [-1, 0.5];
const invalidFields = {
  schema_version: [2, '1'],
  nexus_version: [''],
  submitted_at: ['invalid', '2026-02-30T00:00:00Z', '2026-04-28T00:00:00'],
  results: [[]],
  gpu_model: [''],
  vram_gb: wholeNumbers,
  cpu: [''],
  ram_gb: wholeNumbers,
  os: [''],
  arch: [''],
  model: [''],
  task: [''],
  tokens_per_second: [-1],
  time_to_first_token_ms: wholeNumbers,
  total_duration_ms: wholeNumbers,
  prompt_tokens: wholeNumbers,
  completion_tokens: wholeNumbers,
  passed_quality_check: ['false', 1],
};

for (const [field, values] of Object.entries(invalidFields)) {
  test(`benchmark rejects invalid ${field}`, () => {
    for (const value of values) {
      const snapshot = structuredClone(example);
      const target = [snapshot, snapshot.hardware, snapshot.results[0]]
        .find(object => Object.hasOwn(object, field));
      target[field] = value;
      assert.equal(validate(snapshot), false, JSON.stringify(value));
    }
  });
}
