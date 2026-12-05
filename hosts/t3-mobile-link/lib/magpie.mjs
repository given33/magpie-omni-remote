import { open } from "node:fs/promises";
import { HttpError } from "./state.mjs";

export function magpieConfig(value) {
  if (value == null) return null;
  try {
    if (typeof value.url !== "string") throw Error();
    const url = new URL(value.url);
    if (url.protocol !== "https:" || url.username || url.password || url.search || url.hash ||
        !value.url.endsWith("/") || typeof value.keyFile !== "string" || !value.keyFile.trim() ||
        (value.name !== undefined && (typeof value.name !== "string" || !value.name.trim() || Buffer.byteLength(value.name) > 96))) throw Error();
    return { url: url.href, keyFile: value.keyFile, ...(value.name === undefined ? {} : { name: value.name }) };
  } catch { throw new HttpError(400, "Invalid Magpie configuration"); }
}

// Read anew for each request, with a bounded read even if the file grows after open.
// Errors never include the file contents, pathname, or underlying I/O exception.
export async function magpiePayload(config, hostRole) {
  if (!config) throw new HttpError(404, "magpie-not-configured");
  let file;
  try {
    file = await open(config.keyFile, "r");
    const stat = await file.stat();
    if (!stat.isFile() || stat.size > 4096) throw Error();
    const bytes = Buffer.alloc(4097);
    const { bytesRead } = await file.read(bytes, 0, bytes.length, 0);
    if (bytesRead > 4096) throw Error();
    const text = bytes.subarray(0, bytesRead).toString("utf8").trim();
    let key = text;
    if (text.includes("=")) {
      const match = /^[ \t]*MAGPIE_WEB_KEY[ \t]*=[ \t]*([^\r\n]*)$/m.exec(text);
      if (!match) throw Error();
      key = match[1].trim();
      if ((key.startsWith('"') && key.endsWith('"')) || (key.startsWith("'") && key.endsWith("'"))) key = key.slice(1, -1).trim();
    } else if (/[\r\n]/.test(text)) throw Error();
    if (!key || /[\r\n\0]/.test(key)) throw Error();
    const role = hostRole === "cloud" ? "cloud" : "desktop";
    return { version: 1, role, name: config.name ?? (role === "cloud" ? "云端 Magpie" : "桌面 Magpie"), url: config.url, webKey: key };
  } catch { throw new HttpError(503, "magpie-key-unavailable"); }
  finally { await file?.close().catch(() => {}); }
}
