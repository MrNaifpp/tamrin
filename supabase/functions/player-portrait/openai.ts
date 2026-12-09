// One call to OpenAI's image edit endpoint: a photo and a prompt in, a PNG out.
// Size, quality and format are fixed here (spec: portrait 1024x1536, high, png);
// the model comes from the OPENAI_IMAGE_MODEL secret so it can change without a deploy.

/// Below the function's wall clock, so a hung call still reaches the code that
/// records the failure (and gives the try back) instead of dying silently.
export const OPENAI_TIMEOUT_MS = 150_000;

export class OpenAIError extends Error {
  constructor(public status: number, message: string) {
    super(message);
    this.name = "OpenAIError";
  }
}

export type EditArgs = {
  apiKey: string;
  model: string;
  prompt: string;
  image: Uint8Array;
  mime: string;
  fetchFn?: typeof fetch;
};

export async function editImage(args: EditArgs): Promise<Uint8Array> {
  const form = new FormData();
  form.append("model", args.model);
  form.append("prompt", args.prompt);
  form.append("size", "1024x1536");
  form.append("quality", "high");
  form.append("output_format", "png");
  const ext = args.mime === "image/png" ? "png" : args.mime === "image/webp" ? "webp" : "jpg";
  form.append("image[]", new File([args.image as Uint8Array<ArrayBuffer>], `photo.${ext}`, { type: args.mime }));

  const res = await (args.fetchFn ?? fetch)("https://api.openai.com/v1/images/edits", {
    method: "POST",
    headers: { Authorization: `Bearer ${args.apiKey}` },
    body: form,
    signal: AbortSignal.timeout(OPENAI_TIMEOUT_MS),
  });
  const body = await res.json().catch(() => ({}));
  if (!res.ok) {
    throw new OpenAIError(res.status, body?.error?.message ?? `OpenAI returned ${res.status}`);
  }
  const b64 = body?.data?.[0]?.b64_json;
  if (typeof b64 !== "string") throw new OpenAIError(res.status, "OpenAI returned no image");
  return Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
}
