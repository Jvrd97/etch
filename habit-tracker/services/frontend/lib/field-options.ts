// [review:need-review] PHASE-03/335
// summary: the answers of a `select` field out of the string they are stored in — a comma list (web, onboarding) or a JSON array (the phone)

/** The answers in order, trimmed, without empty ones. */
export function selectOptions(raw: string | null | undefined): string[] {
  if (!raw) return [];
  return (jsonList(raw) ?? raw.split(',')).map((option) => option.trim()).filter(Boolean);
}

/** The list a JSON array of strings holds; null for any other text, which is a comma list. */
function jsonList(raw: string): string[] | null {
  if (!raw.trimStart().startsWith('[')) return null;
  try {
    const parsed: unknown = JSON.parse(raw);
    return Array.isArray(parsed) && parsed.every((item) => typeof item === 'string') ? parsed : null;
  } catch {
    // «[a], b» is a comma list that happens to start with a bracket.
    return null;
  }
}
