export type UrlValidation =
  | { kind: "ok" }
  | { kind: "invalid"; message: string }
  | { kind: "warn"; message: string };

/**
 * Validate a service URL before saving. Empty is allowed (not configured yet).
 * Only http/https are accepted. Plain http on a remote URL is a warning, since
 * credentials would travel in cleartext.
 */
export function validateServiceUrl(raw: string, kind: "local" | "remote"): UrlValidation {
  const trimmed = raw.trim();
  if (trimmed === "") return { kind: "ok" };

  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    return { kind: "invalid", message: "Not a valid URL" };
  }
  if (parsed.protocol !== "http:" && parsed.protocol !== "https:") {
    return {
      kind: "invalid",
      message: `URL scheme ${parsed.protocol} is not allowed. Use http:// or https://.`,
    };
  }
  if (!parsed.hostname) return { kind: "invalid", message: "URL has no host" };
  if (kind === "remote" && parsed.protocol === "http:") {
    return {
      kind: "warn",
      message: "Remote URL uses http:// — credentials will be sent in cleartext. Prefer https://.",
    };
  }
  return { kind: "ok" };
}

/** Prefix http:// when the user typed just `host:port`, and drop trailing slashes. */
export function normalizeServiceUrl(raw: string): string {
  const trimmed = raw.trim();
  if (trimmed === "") return "";
  const withScheme = /^[a-z][a-z0-9+.-]*:\/\//i.test(trimmed) ? trimmed : `http://${trimmed}`;
  return withScheme.replace(/\/+$/, "");
}

/** Join a base URL and an API path without doubling or dropping slashes. */
export function joinUrl(base: string, path: string): string {
  return `${base.replace(/\/+$/, "")}/${path.replace(/^\/+/, "")}`;
}
