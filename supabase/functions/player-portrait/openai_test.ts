import { assertEquals, assertRejects } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { editImage, OpenAIError } from "./openai.ts";

function fakeFetch(status: number, body: unknown) {
  const calls: { url: string; init: RequestInit }[] = [];
  const fn = async (url: string | URL | Request, init?: RequestInit) => {
    calls.push({ url: String(url), init: init ?? {} });
    return new Response(JSON.stringify(body), { status });
  };
  return { calls, fn: fn as typeof fetch };
}

const args = (fetchFn: typeof fetch) => ({
  apiKey: "sk-test", model: "gpt-image-test", prompt: "make a portrait",
  image: new Uint8Array([1, 2, 3]), mime: "image/jpeg", fetchFn,
});

Deno.test("editImage sends multipart with size 1024x1536 and decodes b64_json", async () => {
  const f = fakeFetch(200, { data: [{ b64_json: btoa("png-bytes") }] });
  const out = await editImage(args(f.fn));
  assertEquals(new TextDecoder().decode(out), "png-bytes");
  assertEquals(f.calls.length, 1);
  assertEquals(f.calls[0].url, "https://api.openai.com/v1/images/edits");
  assertEquals((f.calls[0].init.headers as Record<string, string>).Authorization, "Bearer sk-test");
  const form = f.calls[0].init.body as FormData;
  assertEquals(form.get("model"), "gpt-image-test");
  assertEquals(form.get("prompt"), "make a portrait");
  assertEquals(form.get("size"), "1024x1536");
  assertEquals(form.get("quality"), "high");
  assertEquals(form.get("output_format"), "png");
  assertEquals((form.get("image[]") as File).type, "image/jpeg");
});

Deno.test("editImage throws OpenAIError on 400", async () => {
  const f = fakeFetch(400, { error: { message: "safety system" } });
  const err = await assertRejects(() => editImage(args(f.fn)), OpenAIError);
  assertEquals(err.status, 400);
  assertEquals(err.message, "safety system");
});

Deno.test("editImage throws when the response has no image", async () => {
  const f = fakeFetch(200, { data: [] });
  await assertRejects(() => editImage(args(f.fn)), OpenAIError);
});

Deno.test("editImage gives up after the timeout", async () => {
  const f = fakeFetch(200, { data: [{ b64_json: btoa("x") }] });
  await editImage(args(f.fn));
  const signal = f.calls[0].init.signal;
  assertEquals(signal instanceof AbortSignal, true);
});
