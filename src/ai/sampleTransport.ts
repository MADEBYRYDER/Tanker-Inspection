import { useEffect, useState } from 'react';
import { Platform } from 'react-native';
import { ASSISTANT_SYSTEM, DOCUMENT_SYSTEM, PROBLEM_SYSTEM, SCAN_SYSTEM } from './prompts';
import { SHAPES, jsonFromReply } from './replyShapes';
import type { ImagePayload } from './schemas';

/**
 * Asking the viewer's own Claude, from inside a published page.
 *
 * The gateway exists because an API key shipped in an app bundle is a key you
 * have published. That reasoning is unchanged — but a page published as a
 * claude.ai artifact can reach Claude through the viewer's own session, with no
 * key anywhere in the bundle and nothing for the operator to pay for. It is the
 * only transport that makes automatic identification real in a demo, and it is
 * strictly a browser path: `claude.use` exists nowhere else.
 *
 * Deliberately the second choice. When a gateway is configured it wins, because
 * it is the one that holds the limits, the logging and the account check, and
 * because it is what a shipped app actually uses. This is the fallback that
 * turns "needs a server" into "works right now" for anybody looking at the
 * artifact.
 *
 * The prompts are the gateway's own, imported rather than restated. Two copies
 * of the rules that stop a model inventing a serial number is one copy too many.
 */

const SYSTEM = {
  '/ai/scan': SCAN_SYSTEM,
  '/ai/document': DOCUMENT_SYSTEM,
  '/ai/problem': PROBLEM_SYSTEM,
  '/ai/assistant': ASSISTANT_SYSTEM,
} as const;

export type AiPath = keyof typeof SYSTEM;

export { SHAPES, jsonFromReply };

/** The slice of the artifact runtime this file uses. Narrow on purpose. */
interface SampleOptions {
  images?: Blob[];
  modelTier?: 'quick' | 'default' | 'complex';
}
type SampleFn = ((input: string, options?: SampleOptions) => Promise<{ text: string }>) & {
  json?: (input: string, options?: SampleOptions) => Promise<unknown>;
  limits?: () => Promise<{ images?: boolean }>;
};
interface ClaudeRuntime {
  use(name: string): Promise<SampleFn | null>;
}

function runtime(): ClaudeRuntime | undefined {
  if (Platform.OS !== 'web') return undefined;
  const candidate = (globalThis as { claude?: ClaudeRuntime }).claude;
  return typeof candidate?.use === 'function' ? candidate : undefined;
}

/**
 * Whether this page can ask Claude directly.
 *
 * Resolved once and cached, because `use()` answers late — the contract says it
 * never resolves inside the first run of the script, and returns null after ten
 * seconds when no viewer answers. Screens read the cached answer so they can
 * render immediately and light the feature up when it arrives.
 */
let resolved: Promise<SampleFn | null> | undefined;
export function sampleTransport(): Promise<SampleFn | null> {
  if (!resolved) {
    const claude = runtime();
    resolved = claude
      ? claude.use('sample').catch(() => null)
      : Promise.resolve(null);
  }
  return resolved;
}

let available: boolean | undefined;
/** Synchronous answer for render, once `prepareSampleTransport` has run. */
export function isSampleTransportReady(): boolean {
  return available === true;
}
export async function prepareSampleTransport(): Promise<boolean> {
  available = (await sampleTransport()) !== null;
  return available;
}

export class SampleUnavailableError extends Error {
  constructor() {
    super('This page cannot ask Claude.');
    this.name = 'SampleUnavailableError';
  }
}

/**
 * Whether identification can run, resolved for a screen.
 *
 * A hook rather than a constant because the in-page transport answers late and
 * a screen that read it once at mount would show "unavailable" forever on the
 * page where it actually works. Starts from whatever is already known, so a
 * configured gateway or an already-resolved runtime renders correctly on the
 * first frame and never flickers.
 */
export function useCanIdentify(gatewayConfigured: boolean): boolean {
  const [ready, setReady] = useState(gatewayConfigured || isSampleTransportReady());
  useEffect(() => {
    if (ready) return;
    let alive = true;
    void prepareSampleTransport().then((ok) => {
      if (alive && ok) setReady(true);
    });
    return () => {
      alive = false;
    };
  }, [ready]);
  return ready;
}

/**
 * Images travel as base64 through the gateway and as Blobs through the runtime,
 * so they are rebuilt here rather than re-captured.
 */
function toBlob(image: ImagePayload): Blob {
  const binary = atob(image.data);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) bytes[i] = binary.charCodeAt(i);
  return new Blob([bytes], { type: image.mediaType });
}

/**
 * Runs one AI call through the viewer's Claude and returns the raw JSON value,
 * which the caller validates with the same schema the gateway's answer goes
 * through. Nothing reaches the record that has not been through that schema.
 */
export async function sampleJson(path: AiPath, body: object, shape: string): Promise<unknown> {
  const sample = await sampleTransport();
  if (!sample) throw new SampleUnavailableError();

  const { images, ...rest } = body as { images?: ImagePayload[] } & Record<string, unknown>;
  const canSendImages = (await sample.limits?.())?.images !== false;
  if (images?.length && !canSendImages) throw new SampleUnavailableError();

  /*
   * The system prompt, the request, and the exact shape to answer in. The
   * runtime has no system-prompt parameter and no memory between calls, so all
   * three go in one message every time.
   */
  const prompt = [
    SYSTEM[path],
    '',
    'Answer with JSON only — no prose, no code fence. It must match this shape exactly:',
    shape,
    '',
    'The request:',
    JSON.stringify(rest),
  ].join('\n');

  const options: SampleOptions = {
    modelTier: 'complex',
    ...(images?.length ? { images: images.map(toBlob) } : {}),
  };

  if (typeof sample.json === 'function') return sample.json(prompt, options);

  const { text } = await sample(prompt, options);
  const value = jsonFromReply(text);
  if (value === undefined) throw new SampleUnavailableError();
  return value;
}


