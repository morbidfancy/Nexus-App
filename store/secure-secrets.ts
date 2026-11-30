import * as SecureStore from "expo-secure-store";
import { Platform } from "react-native";
import type { ServiceId } from "@/lib/service-catalog";
import type { ServiceSecrets } from "@/lib/types";

// API keys never go to AsyncStorage: they live in the device keychain/keystore.
// On web (dev preview only) SecureStore is unavailable, so secrets stay in memory.
const memory = new Map<string, string>();
const keyFor = (id: ServiceId) => `nexus.secrets.${id}`;

export async function loadSecrets(id: ServiceId): Promise<ServiceSecrets> {
  const raw =
    Platform.OS === "web" ? memory.get(keyFor(id)) : await SecureStore.getItemAsync(keyFor(id));
  if (!raw) return {};
  try {
    return JSON.parse(raw) as ServiceSecrets;
  } catch {
    return {};
  }
}

export async function saveSecrets(id: ServiceId, secrets: ServiceSecrets): Promise<void> {
  const raw = JSON.stringify(secrets);
  if (Platform.OS === "web") memory.set(keyFor(id), raw);
  else await SecureStore.setItemAsync(keyFor(id), raw);
}
