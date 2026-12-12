type GroqTextPart = {
  type?: unknown;
  text?: unknown;
};

type GroqResponsePayload = {
  choices?: Array<{
    message?: {
      content?: unknown;
    };
  }>;
};

export function extractGroqResponseText(payload: unknown): string {
  if (payload === null || typeof payload !== "object") return "";

  const content = (payload as GroqResponsePayload).choices?.[0]?.message?.content;
  if (typeof content === "string") return content.trim();
  if (!Array.isArray(content)) return "";

  return content
    .flatMap((part: unknown) => {
      if (part === null || typeof part !== "object") return [];
      const candidate = part as GroqTextPart;
      if (candidate.type !== "text" || typeof candidate.text !== "string") return [];
      return [candidate.text.trim()];
    })
    .filter(Boolean)
    .join("\n")
    .trim();
}
