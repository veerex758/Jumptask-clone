export function extractGroqResponseText(payload) {
  const content = payload?.choices?.[0]?.message?.content;
  if (typeof content === "string") return content.trim();
  if (Array.isArray(content)) {
    return content
      .filter((part) => part?.type === "text" && typeof part?.text === "string")
      .map((part) => part.text.trim())
      .filter(Boolean)
      .join("\n")
      .trim();
  }
  return "";
}
