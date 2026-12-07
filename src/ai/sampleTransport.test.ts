import { describe, expect, it } from 'vitest';
import { scanResultSchema } from './schemas';
import { SHAPES, jsonFromReply } from './replyShapes';

/*
 * The in-page transport asks a model for JSON and hands whatever comes back to
 * the same schema the gateway's answer goes through. Two things can go wrong
 * that a type system will not catch: the reply is not clean JSON, and the shape
 * described in the prompt drifts from the shape the schema accepts.
 */

describe('reading a model reply', () => {
  it('takes plain JSON', () => {
    expect(jsonFromReply('{"a":1}')).toEqual({ a: 1 });
  });

  it('takes JSON out of a code fence', () => {
    // Told "JSON only", a model still fences it often enough that trusting the
    // instruction would make the feature flaky for no reason.
    expect(jsonFromReply('```json\n{"a":1}\n```')).toEqual({ a: 1 });
  });

  it('takes JSON after a sentence', () => {
    expect(jsonFromReply('Here is the result:\n\n{"a":{"b":2}}')).toEqual({ a: { b: 2 } });
  });

  it('gives nothing back for a reply with no JSON in it', () => {
    // A refusal, an apology, an empty string. The caller turns this into "add
    // it by hand" rather than writing rubbish into a permanent record.
    expect(jsonFromReply('I cannot read that label.')).toBeUndefined();
    expect(jsonFromReply('')).toBeUndefined();
  });

  it('gives nothing back for braces that are not JSON', () => {
    expect(jsonFromReply('{not json}')).toBeUndefined();
  });
});

describe('the shape asked for', () => {
  it('is itself valid JSON', () => {
    // It goes into the prompt verbatim. A typo here is a malformed example,
    // which is the one thing guaranteed to produce a malformed answer.
    expect(() => JSON.parse(SHAPES['/ai/scan'])).not.toThrow();
  });

  it('names every field the schema requires', () => {
    /*
     * The guard that matters. The prompt's shape and the zod schema are written
     * by hand in two places; if a required field is added to the schema and not
     * to the shape, every reply fails validation and the feature breaks with a
     * message about an unexpected shape rather than about the missing field.
     */
    const shape = JSON.parse(SHAPES['/ai/scan']) as {
      components: Record<string, unknown>[];
      unreadable: unknown;
      guidance: unknown;
    };
    const asked = new Set([...Object.keys(shape), ...Object.keys(shape.components[0]!)]);

    const example = {
      components: [
        {
          category: 'water_heater',
          type: 'Tank water heater',
          name: 'Garage water heater',
          manufacturer: 'Rheem',
          modelNumber: 'XE50T10H45U0',
          serialNumber: 'Q061912345',
          manufacturedYear: 2019,
          manufacturedYearBasis: 'Rheem MMYY serial prefix 0619',
          specs: [
            { key: 'tank_capacity_gallons', label: 'Capacity', value: '50', provenance: 'documented' },
          ],
          warrantyNote: null,
          recommendedMaintenance: ['Flush the tank yearly'],
          confidence: 0.9,
          openQuestions: [],
          notes: 'Electric, 50 gallon.',
        },
      ],
      unreadable: false,
      guidance: '',
    };
    // An answer in the asked-for shape must satisfy the schema.
    expect(() => scanResultSchema.parse(example)).not.toThrow();
    for (const key of [...Object.keys(example), ...Object.keys(example.components[0]!)]) {
      expect(asked.has(key), `the prompt's shape never mentions "${key}"`).toBe(true);
    }
  });

  it('lists the categories the schema accepts', () => {
    // A category the schema rejects is a whole identification thrown away.
    const shape = JSON.parse(SHAPES['/ai/scan']) as { components: { category: string }[] };
    const offered = shape.components[0]!.category.split('|');
    for (const category of offered) {
      expect(() =>
        scanResultSchema.parse({
          components: [
            {
              category,
              type: 't',
              name: 'n',
              manufacturer: null,
              modelNumber: null,
              serialNumber: null,
              manufacturedYear: null,
              manufacturedYearBasis: null,
              specs: [],
              warrantyNote: null,
              recommendedMaintenance: [],
              confidence: 0.5,
              openQuestions: [],
              notes: '',
            },
          ],
          unreadable: false,
          guidance: '',
        }),
      ).not.toThrow();
    }
    expect(offered.length).toBeGreaterThan(5);
  });
});
