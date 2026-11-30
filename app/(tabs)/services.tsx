import { Link } from "expo-router";
import { Pressable, ScrollView, StyleSheet, Switch, Text, View } from "react-native";
import { CATEGORY_LABELS, SERVICE_CATALOG, servicesByCategory } from "@/lib/service-catalog";
import { colors } from "@/lib/theme";
import { useConfigStore } from "@/store/config-store";

export default function Services() {
  const services = useConfigStore((s) => s.services);
  const updateService = useConfigStore((s) => s.updateService);

  return (
    <ScrollView contentContainerStyle={styles.container}>
      {servicesByCategory().map(([category, ids]) => (
        <View key={category} style={styles.section}>
          <Text style={styles.sectionLabel}>{CATEGORY_LABELS[category]}</Text>
          {ids.map((id) => (
            <View key={id} style={styles.row}>
              <Link href={{ pathname: "/service/[id]", params: { id } }} asChild>
                <Pressable style={{ flex: 1 }}>
                  <Text style={styles.name}>{SERVICE_CATALOG[id].name}</Text>
                  <Text style={styles.muted}>{SERVICE_CATALOG[id].tagline}</Text>
                </Pressable>
              </Link>
              <Switch
                value={services[id].enabled}
                onValueChange={(enabled) => updateService(id, { enabled })}
                trackColor={{ true: colors.primary, false: colors.surfaceLight }}
                accessibilityLabel={`Enable ${SERVICE_CATALOG[id].name}`}
              />
            </View>
          ))}
        </View>
      ))}
    </ScrollView>
  );
}

const styles = StyleSheet.create({
  container: { padding: 16, gap: 20 },
  section: { gap: 8 },
  sectionLabel: { color: colors.textMuted, fontSize: 12, fontWeight: "700", textTransform: "uppercase" },
  row: {
    flexDirection: "row",
    alignItems: "center",
    backgroundColor: colors.surface,
    borderRadius: 12,
    padding: 14,
    gap: 12,
  },
  name: { color: colors.text, fontSize: 16, fontWeight: "600" },
  muted: { color: colors.textMuted, fontSize: 13 },
});
