import AsyncStorage from '@react-native-async-storage/async-storage';

/**
 * The server session token, kept apart from the home record.
 *
 * The record store is a big persisted object that gets exported, migrated and
 * reset; a bearer token does not belong in any of those paths. It lives under
 * its own key, is read once, and is attached to every call that spends money on
 * the server (the AI gateway, dispatch).
 *
 * AsyncStorage is not a keychain. Moving this to `expo-secure-store` is a
 * one-file change and should happen before a public release.
 */

const KEY = 'dwella.session.v1';

let token: string | undefined;
let loaded = false;

export async function loadSessionToken(): Promise<string | undefined> {
  if (!loaded) {
    try {
      token = (await AsyncStorage.getItem(KEY)) ?? undefined;
    } catch {
      token = undefined;
    }
    loaded = true;
  }
  return token;
}

export async function setSessionToken(next: string | undefined): Promise<void> {
  token = next;
  loaded = true;
  try {
    if (next) await AsyncStorage.setItem(KEY, next);
    else await AsyncStorage.removeItem(KEY);
  } catch {
    // Storage unavailable: the token still works for this session.
  }
}

/** `Authorization` header for the current session, or nothing when signed out. */
export async function authHeaders(): Promise<Record<string, string>> {
  const current = await loadSessionToken();
  return current ? { Authorization: `Bearer ${current}` } : {};
}
