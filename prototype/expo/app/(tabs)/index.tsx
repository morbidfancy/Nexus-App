import { useQueryClient } from "@tanstack/react-query";
import { Link } from "expo-router";
import { useState } from "react";
import { Pressable, RefreshControl, ScrollView, StyleSheet, Text, View } from "react-native";
import { StatusDot } from "@/components/status-dot";
import { useServiceHealth } from "@/hooks/use-service-health";
import { SERVICE_CATALOG, SERVICE_IDS, type ServiceId } from "@/lib/service-catalog";
import { colors } from "@/lib/theme";
import { useConfigStore } from "@/store/config-store";

function ServiceCard({ id }: { id: ServiceId }) {
  const { data } = useServiceHealth(id);
  const entry = SERVICE_CATALOG[id];
  const detail =
    data?.status === "online"
      ? `Online · ${data.latencyMs} ms${data.version ? ` · v${data.version}` : ""}`
      : data?.status === "offline"
        ? data.error
        : data?.status === "unconfigured"
          ? "No URL configured"
          : "Checking…";
  return (
    <Link href={{ pathname: "/service/[id]", params: { id } }} asChild>
      <Pressable style={styles.card}>
        <View style={styles.row}>
          <StatusDot result={data} />
          <Text style={styles.name}>{entry.name}</Text>
        </View>
        <Text style={styles.muted}>{detail}</Text>
      </Pressable>
    </Link>
  );
}

export default function Dashboard() {
  const services = useConfigStore((s) => s.services);
  const enabled = SERVICE_IDS.filter((id) => services[id].enabled);
  const queryClient = useQueryClient();
  const [refreshing, setRefreshing] = useState(false);

  const onRefresh = async () => {
    setRefreshing(true);
    await queryClient.refetchQueries({ queryKey: ["health"] });
    setRefreshing(false);
  };

  return (
    <ScrollView
      contentContainerStyle={styles.container}
      refreshControl={
        <RefreshControl refreshing={refreshing} onRefresh={onRefresh} tintColor={colors.text} />
      }
    >
      {enabled.length === 0 ? (
        <View style={styles.empty}>
          <Text style={styles.title}>Welcome to Nexus</Text>
          <Text style={styles.muted}>Enable a service in the Services tab to see it here.</Text>
        </View>
      ) : (
        enabled.map((id) => <ServiceCard key={id} id={id} />)
      )}
    </ScrollView>
  );
}

const styles = StyleSheet.create({
  container: { padding: 16, gap: 12 },
  card: {
    backgroundColor: colors.surface,
    borderColor: colors.border,
    borderWidth: StyleSheet.hairlineWidth,
    borderRadius: 12,
    padding: 16,
    gap: 6,
  },
  row: { flexDirection: "row", alignItems: "center", gap: 10 },
  name: { color: colors.text, fontSize: 17, fontWeight: "600" },
  title: { color: colors.text, fontSize: 22, fontWeight: "700" },
  muted: { color: colors.textMuted, fontSize: 14 },
  empty: { paddingTop: 48, alignItems: "center", gap: 8 },
});
