import { View } from "react-native";
import { colors } from "@/lib/theme";
import type { HealthResult } from "@/lib/types";

export function statusColor(result: HealthResult | undefined): string {
  if (!result) return colors.idle;
  if (result.status === "online") return colors.online;
  if (result.status === "offline") return colors.offline;
  return colors.idle;
}

export function StatusDot({ result }: { result: HealthResult | undefined }) {
  return (
    <View
      style={{ width: 10, height: 10, borderRadius: 5, backgroundColor: statusColor(result) }}
      accessibilityLabel={result?.status ?? "checking"}
    />
  );
}
