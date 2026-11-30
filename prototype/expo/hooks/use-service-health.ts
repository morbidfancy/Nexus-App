import { useQuery } from "@tanstack/react-query";
import { probeService } from "@/lib/http-client";
import type { ServiceId } from "@/lib/service-catalog";
import { useConfigStore } from "@/store/config-store";
import { loadSecrets } from "@/store/secure-secrets";

export function useServiceHealth(id: ServiceId) {
  const config = useConfigStore((s) => s.services[id]);
  return useQuery({
    queryKey: ["health", id, config],
    queryFn: async () => probeService(id, config, await loadSecrets(id)),
    enabled: config.enabled,
    refetchInterval: 30_000,
  });
}
