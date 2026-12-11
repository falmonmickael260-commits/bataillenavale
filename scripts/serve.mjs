import http from "node:http";
import net from "node:net";
import { createReadStream } from "node:fs";
import { stat } from "node:fs/promises";
import { spawn } from "node:child_process";
import { resolve, extname, sep } from "node:path";
import { fileURLToPath } from "node:url";

const project = fileURLToPath(new URL("../", import.meta.url));
const root = resolve(process.env.WEB_DIR || resolve(project, "build"));
const port = Number(process.env.PORT || 8080);
const roomsPort = Number(process.env.ROOM_PORT || 8081);
const binary = process.env.GODOT || "godot";
const files = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".wasm": "application/wasm",
  ".pck": "application/octet-stream",
  ".png": "image/png",
  ".webp": "image/webp",
  ".svg": "image/svg+xml",
  ".json": "application/json; charset=utf-8",
};
if (![port, roomsPort].every(v => Number.isInteger(v) && v > 0 && v < 65536) || port === roomsPort) {
  throw new Error("PORT et ROOM_PORT doivent être deux ports différents.");
}
const godot = spawn(binary, ["--headless", "--path", project, "--script", "res://room_server.gd"], {
  stdio: "inherit",
  env: { ...process.env, ROOM_BIND: "127.0.0.1", ROOM_PORT: String(roomsPort) },
});
godot.once("error", err => {
  console.error("Serveur Godot indisponible :", err.message);
  process.exit(1);
});
godot.once("exit", code => process.exit(code ?? 0));

const server = http.createServer({ requestTimeout: 15000, headersTimeout: 10000 }, async (req, res) => {
  if (!["GET", "HEAD"].includes(req.method)) {
    res.writeHead(405, { Allow: "GET, HEAD" }).end();
    return;
  }
  let pathname;
  try {
    pathname = decodeURIComponent(new URL(req.url, "http://localhost").pathname);
  } catch {
    res.writeHead(400).end();
    return;
  }
  if (pathname === "/healthz") {
    const probe = net.connect(roomsPort, "127.0.0.1");
    probe.setTimeout(1500, () => probe.destroy(new Error("timeout")));
    probe.once("connect", () => { probe.destroy(); res.writeHead(200).end("ok"); });
    probe.once("error", () => res.writeHead(503).end());
    return;
  }
  const path = resolve(root, "." + (pathname === "/" ? "/index.html" : pathname));
  if (!path.startsWith(root + sep) || !files[extname(path)]) {
    res.writeHead(404).end();
    return;
  }
  const type = extname(path);
  const zipped = [".wasm", ".pck"].includes(type) && /(?:^|,|\s)gzip(?:$|,|\s)/i.test(req.headers["accept-encoding"] || "")
    ? await stat(path + ".gz").catch(() => null) : null;
  const compressed = zipped?.isFile() === true;
  const file = compressed ? zipped : await stat(path).catch(() => null);
  if (!file?.isFile()) {
    res.writeHead(404).end();
    return;
  }
  res.writeHead(200, {
    "Content-Type": files[type],
    "Content-Length": file.size,
    ...([".wasm", ".pck"].includes(type) ? { Vary: "Accept-Encoding" } : {}),
    ...(compressed ? { "Content-Encoding": "gzip" } : {}),
    "Cache-Control": "no-cache",
    "X-Content-Type-Options": "nosniff",
  });
  if (req.method === "HEAD") {
    res.end();
  } else {
    createReadStream(compressed ? path + ".gz" : path).on("error", () => res.destroy()).pipe(res);
  }
});
server.on("upgrade", (req, client, head) => {
  const key = req.headers["sec-websocket-key"];
  if (req.method !== "GET" || req.url !== "/rooms" ||
      String(req.headers.upgrade).toLowerCase() !== "websocket" ||
      req.headers["sec-websocket-version"] !== "13" ||
      typeof key !== "string" || !/^[A-Za-z0-9+/]{22}==$/.test(key)) {
    client.end("HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n");
    return;
  }
  const upstream = net.connect(roomsPort, "127.0.0.1");
  upstream.setTimeout(5000, () => upstream.destroy());
  upstream.once("connect", () => {
    upstream.setTimeout(0);
    upstream.write([
      "GET /rooms HTTP/1.1",
      "Host: localhost",
      "Connection: Upgrade",
      "Upgrade: websocket",
      "Sec-WebSocket-Version: 13",
      "Sec-WebSocket-Key: " + key,
      "", "",
    ].join("\r\n"));
    if (head.length) upstream.write(head);
    client.pipe(upstream);
    upstream.pipe(client);
  });
  upstream.on("error", () => client.destroy());
  client.on("error", () => upstream.destroy());
  client.on("close", () => upstream.destroy());
  upstream.on("close", () => client.destroy());
});
server.on("error", (error) => {
  console.error(error.message);
  godot.kill("SIGTERM");
  process.exitCode = 1;
});
server.listen(port, "0.0.0.0", () => console.log("Bataille navale : port", port));
for (const name of ["SIGTERM", "SIGINT"]) {
  process.on(name, () => {
    godot.kill("SIGTERM");
    server.close();
  });
}
