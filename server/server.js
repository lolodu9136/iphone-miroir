// Sert la page web et met en relation un navigateur et un iPhone grâce à un code.
// La vidéo ne passe jamais ici : seuls les messages de mise en relation transitent.
import http from "node:http";
import { readFileSync } from "node:fs";
import { randomInt, createHmac } from "node:crypto";
import { WebSocketServer } from "ws";

const PORT = Number(process.env.PORT || 3000);
const CODE_TTL = Number(process.env.CODE_TTL_SECONDS || 300) * 1000;
const TRUST_PROXY = process.env.TRUST_PROXY === "1"; // à activer derrière Render, nginx...
const MAX_FAILS = 10; // codes faux tolérés par adresse IP et par minute
const MAX_SOCKETS_PER_IP = 20;

const page = readFileSync(new URL("./public/index.html", import.meta.url));

const server = http.createServer((req, res) => {
  const path = req.url.split("?")[0];
  if (path === "/health") return res.writeHead(200).end("ok");
  if (path !== "/") return res.writeHead(404).end("Introuvable");
  res.writeHead(200, {
    "content-type": "text/html; charset=utf-8",
    "cache-control": "no-cache",
    "x-frame-options": "DENY",
    "referrer-policy": "no-referrer",
  });
  res.end(page);
});

function iceServers() {
  const list = [{ urls: ["stun:stun.l.google.com:19302"] }];
  const { TURN_URLS, TURN_SECRET, TURN_USERNAME, TURN_CREDENTIAL } = process.env;
  if (!TURN_URLS) return list;
  const urls = TURN_URLS.split(",").map((s) => s.trim());
  if (TURN_SECRET) {
    // Identifiants temporaires (coturn, option use-auth-secret)
    const username = String(Math.floor(Date.now() / 1000) + 12 * 3600);
    const credential = createHmac("sha1", TURN_SECRET).update(username).digest("base64");
    list.push({ urls, username, credential });
  } else {
    list.push({ urls, username: TURN_USERNAME, credential: TURN_CREDENTIAL });
  }
  return list;
}

const waiting = new Map(); // code -> navigateur en attente
const fails = new Map(); // ip -> nombre de codes faux
const sockets = new Map(); // ip -> connexions ouvertes
setInterval(() => fails.clear(), 60_000).unref();

const send = (ws, msg) => ws.readyState === 1 && ws.send(JSON.stringify(msg));

function clearCode(ws) {
  if (ws.code) waiting.delete(ws.code);
  clearTimeout(ws.codeTimer);
  ws.code = null;
}

function giveCode(ws) {
  clearCode(ws);
  let code;
  do code = String(randomInt(0, 1_000_000)).padStart(6, "0");
  while (waiting.has(code));
  ws.code = code;
  waiting.set(code, ws);
  ws.codeTimer = setTimeout(() => giveCode(ws), CODE_TTL);
  send(ws, { type: "code", code, expiresIn: CODE_TTL / 1000 });
}

function unpair(ws) {
  const peer = ws.peer;
  if (!peer) return;
  ws.peer = peer.peer = null;
  send(peer, { type: "peer-left" });
}

function clientIp(req) {
  const xff = req.headers["x-forwarded-for"];
  // Le dernier élément est ajouté par notre proxy ; les précédents sont falsifiables.
  if (TRUST_PROXY && xff) return xff.split(",").pop().trim();
  return req.socket.remoteAddress;
}

const wss = new WebSocketServer({ server, path: "/ws", maxPayload: 64 * 1024 });

wss.on("connection", (ws, req) => {
  const ip = clientIp(req);
  const open = (sockets.get(ip) || 0) + 1;
  sockets.set(ip, open);
  ws.on("close", () => {
    const n = sockets.get(ip) - 1;
    n > 0 ? sockets.set(ip, n) : sockets.delete(ip);
    clearCode(ws);
    unpair(ws);
  });
  ws.on("error", () => {});
  if (open > MAX_SOCKETS_PER_IP) return ws.close(1008, "trop de connexions");

  ws.alive = true;
  ws.on("pong", () => (ws.alive = true));

  ws.on("message", (raw) => {
    let msg;
    try { msg = JSON.parse(raw); } catch { return; }
    if (!msg || typeof msg !== "object") return;

    switch (msg.type) {
      case "create": // navigateur : demande un code
        if (ws.role === "host") return;
        ws.role = "viewer";
        unpair(ws);
        return giveCode(ws);

      case "join": { // iPhone : envoie le code lu sur le navigateur
        if (ws.role === "viewer" || ws.peer) return;
        ws.role = "host";
        if ((fails.get(ip) || 0) >= MAX_FAILS) return send(ws, { type: "error", reason: "too-many" });
        const viewer = waiting.get(String(msg.code));
        if (!viewer) {
          fails.set(ip, (fails.get(ip) || 0) + 1);
          return send(ws, { type: "error", reason: "bad-code" });
        }
        clearCode(viewer); // usage unique
        ws.peer = viewer;
        viewer.peer = ws;
        const joined = { type: "joined", iceServers: iceServers() };
        send(viewer, joined);
        return send(ws, joined);
      }

      case "leave":
        return unpair(ws);

      case "offer":
      case "answer":
        if (ws.peer && typeof msg.sdp === "string") send(ws.peer, { type: msg.type, sdp: msg.sdp });
        return;

      case "candidate":
        if (ws.peer) send(ws.peer, { type: "candidate", candidate: msg.candidate });
    }
  });
});

// Garde les connexions ouvertes et ferme celles qui ne répondent plus.
setInterval(() => {
  for (const ws of wss.clients) {
    if (!ws.alive) { ws.terminate(); continue; }
    ws.alive = false;
    ws.ping();
  }
}, 25_000).unref();

server.listen(PORT, () => console.log(`Serveur prêt : http://localhost:${PORT}`));
