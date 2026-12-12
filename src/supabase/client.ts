// Polyfills first: supabase-js and the session cipher need them on native.
import 'react-native-get-random-values';
import { setupURLPolyfill } from 'react-native-url-polyfill';
import AsyncStorage from '@react-native-async-storage/async-storage';
import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import * as aesjs from 'aes-js';
import Constants from 'expo-constants';
import * as SecureStore from 'expo-secure-store';
import { AppState, Platform } from 'react-native';
import {
  SupabaseConfigError,
  checkSupabaseConnection,
  parseSupabaseConfig,
  type ConnectionCheck,
  type SupabaseConfig,
} from './config';

/**
 * The one Supabase client the app uses.
 *
 * Built lazily, and only when the build has a project URL and publishable key —
 * without them the app keeps working on the device exactly as before, which is
 * the whole point of building the record offline-first.
 *
 * Step 1 of SUPABASE-PLAN.md only adds this file. Nothing calls it yet: sign-in
 * moves here in step 4, and sync in step 6.
 */

if (Platform.OS !== 'web') setupURLPolyfill();

/**
 * Session storage on a phone: encrypted at rest.
 *
 * The session holds a refresh token, which is a long-lived key to the account,
 * so it should not sit in AsyncStorage in the clear. The keychain
 * (expo-secure-store) is the right place for secrets but cannot reliably hold
 * values over 2 KB, and a Supabase session is larger. So, following Supabase's
 * Expo guide: each write makes a fresh random AES-256 key, keeps that key in the
 * keychain, and stores only the ciphertext in AsyncStorage. A copied
 * AsyncStorage is useless without the device's keychain.
 *
 * A fresh key per write is what makes counter mode safe here: no key ever
 * encrypts two values.
 */
const encryptedSessionStorage = {
  async getItem(key: string): Promise<string | null> {
    const cipherHex = await AsyncStorage.getItem(key);
    if (!cipherHex) return null;
    const keyHex = await SecureStore.getItemAsync(key);
    if (!keyHex) return null;
    const cipher = new aesjs.ModeOfOperation.ctr(aesjs.utils.hex.toBytes(keyHex), new aesjs.Counter(1));
    return aesjs.utils.utf8.fromBytes(cipher.decrypt(aesjs.utils.hex.toBytes(cipherHex)));
  },
  async setItem(key: string, value: string): Promise<void> {
    const encryptionKey = crypto.getRandomValues(new Uint8Array(32));
    const cipher = new aesjs.ModeOfOperation.ctr(encryptionKey, new aesjs.Counter(1));
    const encrypted = cipher.encrypt(aesjs.utils.utf8.toBytes(value));
    await SecureStore.setItemAsync(key, aesjs.utils.hex.fromBytes(encryptionKey), {
      keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK,
    });
    await AsyncStorage.setItem(key, aesjs.utils.hex.fromBytes(encrypted));
  },
  async removeItem(key: string): Promise<void> {
    await AsyncStorage.removeItem(key);
    await SecureStore.deleteItemAsync(key);
  },
};

function readConfig(): SupabaseConfig | undefined {
  // Read as literal `process.env.EXPO_PUBLIC_…` so Expo inlines them at build time.
  const extra = Constants.expoConfig?.extra as
    | { supabaseUrl?: string; supabasePublishableKey?: string }
    | undefined;
  return parseSupabaseConfig(
    process.env.EXPO_PUBLIC_SUPABASE_URL || extra?.supabaseUrl,
    process.env.EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY || extra?.supabasePublishableKey,
  );
}

let cachedConfig: SupabaseConfig | undefined | null = null;
function config(): SupabaseConfig | undefined {
  if (cachedConfig === null) cachedConfig = readConfig();
  return cachedConfig;
}

/** Whether this build has Supabase settings at all. */
export function isSupabaseConfigured(): boolean {
  return config() !== undefined;
}

let client: SupabaseClient | undefined;

/** The shared client. Throws if the build has no Supabase settings — check `isSupabaseConfigured` first. */
export function getSupabase(): SupabaseClient {
  if (client) return client;
  const settings = config();
  if (!settings) {
    throw new SupabaseConfigError(
      'Supabase is not configured: set EXPO_PUBLIC_SUPABASE_URL and EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY.',
    );
  }
  const native = Platform.OS !== 'web';
  client = createClient(settings.url, settings.publishableKey, {
    auth: {
      // On the web, supabase-js keeps the session in the browser's localStorage.
      storage: native ? encryptedSessionStorage : undefined,
      autoRefreshToken: true,
      persistSession: true,
      // Sign-in is by six-digit code, never by a link back into the app.
      detectSessionInUrl: false,
    },
  });

  if (native) {
    /*
     * Supabase's guidance for React Native: refresh the session only while the
     * app is in the foreground, so a backgrounded phone is not woken to do it.
     */
    if (AppState.currentState === 'active') client.auth.startAutoRefresh();
    AppState.addEventListener('change', (state) => {
      if (state === 'active') client?.auth.startAutoRefresh();
      else client?.auth.stopAutoRefresh();
    });
  }
  return client;
}

/** Whether the configured project can be reached with this build's key. */
export async function checkConnection(): Promise<ConnectionCheck> {
  const settings = config();
  if (!settings) return { ok: false, status: 0, detail: 'Supabase is not configured on this build.' };
  return checkSupabaseConnection(settings);
}
