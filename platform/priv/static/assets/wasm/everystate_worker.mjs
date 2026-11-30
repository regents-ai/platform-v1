import { check, conform, init } from "./everystate.mjs";

try {
  const response = await fetch(new URL("./everystate.wasm", import.meta.url));
  if (!response.ok) throw new Error(`Could not load Everystate (HTTP ${response.status}).`);
  await init(response);

  self.onmessage = ({ data: { root, tla, config, trace, includeCheck } }) => {
    try {
      const input = { root, modules: { [root]: tla }, config };
      const output = trace === undefined
        ? check(input)
        : { result: conform({ ...input, trace }), check: includeCheck ? check(input).result : undefined };
      self.postMessage(output);
    } catch (error) {
      self.postMessage({ error: String(error.message ?? error) });
    }
  };
  self.postMessage({ ready: true });
} catch (error) {
  self.postMessage({ error: String(error.message ?? error) });
}
