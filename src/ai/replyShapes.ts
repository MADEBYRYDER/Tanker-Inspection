/**
 * What the in-page transport asks for, and how it reads the answer.
 *
 * Kept apart from `sampleTransport.ts` because everything here is pure: no
 * React, no react-native, no browser. That makes it testable on its own, which
 * matters more than usual — these two pieces are the ones standing between a
 * model's reply and a permanent home record, and they are the ones that break
 * quietly when the schema moves.
 */

/**
 * The JSON out of a model's reply.
 *
 * A model told "JSON only" still occasionally fences it or writes a sentence
 * first. Taking the outermost braces is more robust than trusting the
 * instruction — and the schema check behind this is what actually decides
 * whether the answer is usable, so being generous here costs nothing.
 *
 * Returns undefined rather than throwing, so the caller decides what a reply
 * with no JSON in it means.
 */
export function jsonFromReply(text: string): unknown {
  const start = text.indexOf('{');
  const end = text.lastIndexOf('}');
  if (start === -1 || end <= start) return undefined;
  try {
    return JSON.parse(text.slice(start, end + 1));
  } catch {
    return undefined;
  }
}

/**
 * The answer shapes, written out for the prompt.
 *
 * Hand-written rather than generated from the zod schemas: `zod-to-json-schema`
 * is not a dependency here, and a short readable shape in the prompt gets a
 * better answer than a full JSON Schema does. The schemas remain the thing that
 * decides whether a reply is acceptable — this is only how it is asked for, and
 * `sampleTransport.test.ts` checks the two have not drifted apart.
 */
export const SHAPES = {
  '/ai/scan': `{"components":[{"category":"hvac|water_heater|roof|electrical|plumbing|appliance|windows|exterior|flooring|safety|structure|other","type":"string","name":"string","manufacturer":"string|null","modelNumber":"string|null","serialNumber":"string|null","manufacturedYear":"number|null","manufacturedYearBasis":"string|null","specs":[{"key":"snake_case","label":"string","value":"string","provenance":"documented|contractor|estimated|unknown"}],"warrantyNote":"string|null","recommendedMaintenance":["string"],"confidence":0.0,"openQuestions":["string"],"notes":"string"}],"unreadable":false,"guidance":"string"}`,
} as const;
