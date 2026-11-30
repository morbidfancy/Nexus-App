import AsyncStorage from "@react-native-async-storage/async-storage";
import { create } from "zustand";
import { createJSONStorage, persist } from "zustand/middleware";
import type { ServiceId } from "@/lib/service-catalog";
import type { ServiceConfig, ServicesConfig } from "@/lib/types";
import { CONFIG_VERSION, defaultServicesConfig, sanitizeServicesConfig } from "@/store/config-schema";

interface ConfigState {
  services: ServicesConfig;
  updateService: (id: ServiceId, patch: Partial<ServiceConfig>) => void;
  reset: () => void;
}

export const useConfigStore = create<ConfigState>()(
  persist(
    (set) => ({
      services: defaultServicesConfig(),
      updateService: (id, patch) =>
        set((s) => ({ services: { ...s.services, [id]: { ...s.services[id], ...patch } } })),
      reset: () => set({ services: defaultServicesConfig() }),
    }),
    {
      name: "nexus-config",
      version: CONFIG_VERSION,
      storage: createJSONStorage(() => AsyncStorage),
      partialize: (s) => ({ services: s.services }),
      merge: (persisted, current) => ({
        ...current,
        services: sanitizeServicesConfig((persisted as { services?: unknown } | undefined)?.services),
      }),
    },
  ),
);
