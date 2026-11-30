import { useQueryClient } from "@tanstack/react-query";
import { Stack, useLocalSearchParams } from "expo-router";
import { useEffect, useState } from "react";
import { Pressable, ScrollView, StyleSheet, Switch, Text, TextInput, View } from "react-native";
import { probeService } from "@/lib/http-client";
import { SERVICE_CATALOG, isServiceId } from "@/lib/service-catalog";
import { colors } from "@/lib/theme";
import type { HealthResult, ServiceSecrets } from "@/lib/types";
import { normalizeServiceUrl, validateServiceUrl, type UrlValidation } from "@/lib/url-validation";
import { useConfigStore } from "@/store/config-store";
import { loadSecrets, saveSecrets } from "@/store/secure-secrets";

function Field(props: {
  label: string;
  value: string;
  onChangeText: (v: string) => void;
  placeholder?: string;
  secure?: boolean;
  validation?: UrlValidation;
}) {
  const v = props.validation;
  return (
    <View style={{ gap: 6 }}>
      <Text style={styles.label}>{props.label}</Text>
      <TextInput
        style={styles.input}
        value={props.value}
        onChangeText={props.onChangeText}
        placeholder={props.placeholder}
        placeholderTextColor={colors.idle}
        secureTextEntry={props.secure}
        autoCapitalize="none"
        autoCorrect={false}
      />
      {v && v.kind !== "ok" ? (
        <Text style={{ color: v.kind === "invalid" ? colors.offline : colors.warn, fontSize: 13 }}>
          {v.message}
        </Text>
      ) : null}
    </View>
  );
}

export default function ServiceConfigScreen() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const config = useConfigStore((s) => (isServiceId(id) ? s.services[id] : undefined));
  const updateService = useConfigStore((s) => s.updateService);
  const queryClient = useQueryClient();

  const [localUrl, setLocalUrl] = useState(config?.localUrl ?? "");
  const [remoteUrl, setRemoteUrl] = useState(config?.remoteUrl ?? "");
  const [useRemote, setUseRemote] = useState(config?.useRemote ?? false);
  const [secrets, setSecrets] = useState<ServiceSecrets>({});
  const [result, setResult] = useState<HealthResult | null>(null);
  const [testing, setTesting] = useState(false);

  useEffect(() => {
    if (isServiceId(id)) loadSecrets(id).then(setSecrets);
  }, [id]);

  if (!isServiceId(id) || !config) {
    return (
      <View style={styles.container}>
        <Text style={styles.label}>Unknown service “{String(id)}”.</Text>
      </View>
    );
  }
  const entry = SERVICE_CATALOG[id];
  const localCheck = validateServiceUrl(normalizeServiceUrl(localUrl), "local");
  const remoteCheck = validateServiceUrl(normalizeServiceUrl(remoteUrl), "remote");
  const canSave = localCheck.kind !== "invalid" && remoteCheck.kind !== "invalid";

  const draft = {
    ...config,
    localUrl: normalizeServiceUrl(localUrl),
    remoteUrl: normalizeServiceUrl(remoteUrl),
    useRemote,
  };

  const onTest = async () => {
    setTesting(true);
    setResult(await probeService(id, draft, secrets));
    setTesting(false);
  };

  const onSave = async () => {
    await saveSecrets(id, secrets);
    updateService(id, { ...draft, enabled: true });
    queryClient.invalidateQueries({ queryKey: ["health", id] });
    setResult(null);
  };

  return (
    <ScrollView contentContainerStyle={styles.container}>
      <Stack.Screen options={{ title: entry.name }} />
      <Field
        label="Local URL"
        value={localUrl}
        onChangeText={setLocalUrl}
        placeholder={`192.168.1.10:${entry.defaultPort}`}
        validation={localCheck}
      />
      <Field
        label="Remote URL"
        value={remoteUrl}
        onChangeText={setRemoteUrl}
        placeholder={`https://${id}.example.com`}
        validation={remoteCheck}
      />
      <View style={styles.switchRow}>
        <Text style={styles.label}>Use remote URL</Text>
        <Switch value={useRemote} onValueChange={setUseRemote} />
      </View>
      {entry.authShape === "apiKey" ? (
        <Field
          label="API key"
          value={secrets.apiKey ?? ""}
          onChangeText={(apiKey) => setSecrets((s) => ({ ...s, apiKey }))}
          secure
        />
      ) : null}
      {entry.authShape === "userPass" ? (
        <>
          <Field
            label="Username"
            value={secrets.username ?? ""}
            onChangeText={(username) => setSecrets((s) => ({ ...s, username }))}
          />
          <Field
            label="Password"
            value={secrets.password ?? ""}
            onChangeText={(password) => setSecrets((s) => ({ ...s, password }))}
            secure
          />
        </>
      ) : null}

      <View style={styles.buttons}>
        <Pressable style={[styles.button, styles.secondary]} onPress={onTest} disabled={testing}>
          <Text style={styles.buttonText}>{testing ? "Testing…" : "Test connection"}</Text>
        </Pressable>
        <Pressable
          style={[styles.button, !canSave && { opacity: 0.4 }]}
          onPress={onSave}
          disabled={!canSave}
        >
          <Text style={styles.buttonText}>Save</Text>
        </Pressable>
      </View>
      {result ? (
        <Text
          style={{ color: result.status === "online" ? colors.online : colors.offline }}
          accessibilityLiveRegion="polite"
        >
          {result.status === "online"
            ? `Connected in ${result.latencyMs} ms${result.version ? ` (v${result.version})` : ""}`
            : result.status === "offline"
              ? result.error
              : "Enter a URL first"}
        </Text>
      ) : null}
    </ScrollView>
  );
}

const styles = StyleSheet.create({
  container: { padding: 16, gap: 16 },
  label: { color: colors.text, fontSize: 14, fontWeight: "600" },
  input: {
    backgroundColor: colors.surface,
    borderColor: colors.border,
    borderWidth: 1,
    borderRadius: 10,
    color: colors.text,
    paddingHorizontal: 12,
    paddingVertical: 10,
    fontSize: 15,
  },
  switchRow: { flexDirection: "row", justifyContent: "space-between", alignItems: "center" },
  buttons: { flexDirection: "row", gap: 12 },
  button: {
    flex: 1,
    backgroundColor: colors.primary,
    borderRadius: 10,
    paddingVertical: 12,
    alignItems: "center",
  },
  secondary: { backgroundColor: colors.surfaceLight },
  buttonText: { color: "#fff", fontWeight: "600" },
});
