# create_files.ps1
# Run this from inside your project folder (C:\Users\Jacob\projects\cfb-ticker-overlay)
# It will create the missing project files but will NOT touch public\logo.png.

# ensure public folder exists
if (-not (Test-Path -Path ".\public")) {
  New-Item -ItemType Directory -Path ".\public" | Out-Null
}

# package.json
$pkg = @'
{
  "name": "cfb-ticker-overlay",
  "version": "1.0.0",
  "description": "Live CFB + NHL ticker overlay (Top 25 + rivalries) for streaming",
  "main": "server.js",
  "scripts": {
    "start": "node server.js"
  },
  "dependencies": {
    "cors": "^2.8.5",
    "express": "^4.18.2",
    "node-fetch": "^2.6.12"
  },
  "engines": {
    "node": ">=14"
  }
}
'@
Set-Content -Path ".\package.json" -Value $pkg -Encoding UTF8

# server.js
$server = @'
const express = require("express");
const fetch = require("node-fetch");
const cors = require("cors");
const path = require("path");

const app = express();
app.use(cors());
app.use(express.static(path.join(__dirname, "public")));

const POLL_INTERVAL_MS = 15000;
let latestData = { updatedAt: 0, games: [] };
let sseClients = [];

/* Basic rivalry list - edit as needed */
const RIVALRIES = [
  [["alabama"], ["auburn"]],
  [["ohio state", "ohio"], ["michigan"]],
  [["oklahoma"], ["texas"]],
  [["usc"], ["ucla"]],
  [["florida"], ["florida state", "fsu"]],
  [["army"], ["navy"]]
];

function teamNameTokens(team) {
  const tokens = [];
  if (!team) return tokens;
  const fields = [team.abbreviation, team.displayName, team.shortDisplayName, team.name, team.location, team.fullName, team.shortName];
  fields.forEach(f => { if (f) tokens.push(String(f).toLowerCase()); });
  return tokens;
}

function teamsMatchKeywords(teamTokens, keywords) {
  for (const kw of keywords) {
    const low = kw.toLowerCase();
    for (const t of teamTokens) {
      if (t.includes(low) || low.includes(t)) return true;
    }
  }
  return false;
}

function isRivalryMatch(homeTeamObj, awayTeamObj) {
  const homeTokens = teamNameTokens(homeTeamObj);
  const awayTokens = teamNameTokens(awayTeamObj);
  for (const pair of RIVALRIES) {
    const [aKeys, bKeys] = pair;
    if (teamsMatchKeywords(homeTokens, aKeys) && teamsMatchKeywords(awayTokens, bKeys)) return true;
    if (teamsMatchKeywords(homeTokens, bKeys) && teamsMatchKeywords(awayTokens, aKeys)) return true;
  }
  return false;
}

async function fetchCFB() {
  try {
    const resp = await fetch("https://site.api.espn.com/apis/site/v2/sports/football/college-football/scoreboard");
    if (!resp.ok) return [];
    const json = await resp.json();
    const events = json.events || [];
    const todayUTC = new Date().toISOString().slice(0,10);

    const games = events.map(event => {
      const competition = (event.competitions && event.competitions[0]) || {};
      const competitors = competition.competitors || [];
      const homeComp = competitors.find(c => c.homeAway === "home") || {};
      const awayComp = competitors.find(c => c.homeAway === "away") || {};
      const homeTeam = homeComp.team || {};
      const awayTeam = awayComp.team || {};
      const statusObj = event.status || {};
      const statusType = statusObj.type || {};
      const displayClock = statusObj.displayClock || "";
      const period = statusObj.period || "";
      const statusText = statusType.shortDetail || statusType.detail || statusType.name || "";

      const eventDate = event.date || "";
      const eventDay = eventDate ? new Date(eventDate).toISOString().slice(0,10) : "";
      const isToday = eventDay === todayUTC;

      const awayRankRaw = awayComp.rank || (awayTeam && awayTeam.rank) || null;
      const homeRankRaw = homeComp.rank || (homeTeam && homeTeam.rank) || null;
      const awayRank = awayRankRaw ? parseInt(String(awayRankRaw).replace("#",""), 10) : null;
      const homeRank = homeRankRaw ? parseInt(String(homeRankRaw).replace("#",""), 10) : null;

      const awayScore = typeof awayComp.score !== "undefined" ? awayComp.score : (awayComp.pointTotal || "0");
      const homeScore = typeof homeComp.score !== "undefined" ? homeComp.score : (homeComp.pointTotal || "0");

      const isTop25 = (awayRank && awayRank >=1 && awayRank <=25) || (homeRank && homeRank >=1 && homeRank <=25);
      const rivalry = isRivalryMatch(homeTeam, awayTeam);

      const awayAbbr = (awayTeam && (awayTeam.abbreviation || awayTeam.shortName || awayTeam.displayName)) || "AWAY";
      const homeAbbr = (homeTeam && (homeTeam.abbreviation || homeTeam.shortName || homeTeam.displayName)) || "HOME";

      const awayLabel = awayRank ? `#${awayRank} ${awayAbbr}` : awayAbbr;
      const homeLabel = homeRank ? `#${homeRank} ${homeAbbr}` : homeAbbr;
      const summaryParts = [`${awayLabel} ${awayScore} - ${homeLabel} ${homeScore}`];
      const statusParts = [];
      if (statusText) statusParts.push(statusText);
      if (displayClock) statusParts.push(displayClock);
      if (period) statusParts.push("Q" + period);
      if (statusParts.length) summaryParts.push(`(${statusParts.join(" ")})`);
      if (rivalry) summaryParts.push("[RIVALRY]");

      return {
        id: event.id,
        league: "CFB",
        summary: summaryParts.join(" "),
        status: statusType.name || "",
        updated: event.date || "",
        isToday,
        isTop25,
        isRivalry: rivalry,
        home: { abbr: homeAbbr, score: homeScore, rank: homeRank },
        away: { abbr: awayAbbr, score: awayScore, rank: awayRank }
      };
    }).filter(Boolean);

    return games.filter(g => g.isToday && (g.isTop25 || g.isRivalry));
  } catch (err) {
    console.error("Error fetching CFB:", err && err.message);
    return [];
  }
}

async function fetchNHL() {
  try {
    const resp = await fetch("https://site.api.espn.com/apis/site/v2/sports/hockey/nhl/scoreboard");
    if (!resp.ok) return [];
    const json = await resp.json();
    const events = json.events || [];
    const todayUTC = new Date().toISOString().slice(0,10);

    const games = events.map(event => {
      const competition = (event.competitions && event.competitions[0]) || {};
      const competitors = competition.competitors || [];
      const homeComp = competitors.find(c => c.homeAway === "home") || {};
      const awayComp = competitors.find(c => c.homeAway === "away") || {};
      const homeTeam = homeComp.team || {};
      const awayTeam = awayComp.team || {};
      const statusObj = event.status || {};
      const statusType = statusObj.type || "";
      const displayClock = statusObj.displayClock || "";
      const period = statusObj.period || "";
      const statusText = (statusType && statusType.shortDetail) || "";

      const eventDate = event.date || "";
      const eventDay = eventDate ? new Date(eventDate).toISOString().slice(0,10) : "";
      const isToday = eventDay === todayUTC;

      const awayScore = typeof awayComp.score !== "undefined" ? awayComp.score : (awayComp.pointTotal || "0");
      const homeScore = typeof homeComp.score !== "undefined" ? homeComp.score : (homeComp.pointTotal || "0");

      const awayAbbr = (awayTeam && (awayTeam.abbreviation || awayTeam.shortName || awayTeam.displayName)) || "AWAY";
      const homeAbbr = (homeTeam && (homeTeam.abbreviation || homeTeam.shortName || homeTeam.displayName)) || "HOME";

      const summaryParts = [`${awayAbbr} ${awayScore} - ${homeAbbr} ${homeScore}`];
      const statusParts = [];
      if (statusText) statusParts.push(statusText);
      if (displayClock) statusParts.push(displayClock);
      if (period) statusParts.push("P" + period);
      if (statusParts.length) summaryParts.push(`(${statusParts.join(" ")})`);

      return {
        id: event.id,
        league: "NHL",
        summary: summaryParts.join(" "),
        status: statusType.name || "",
        updated: event.date || "",
        isToday,
        home: { abbr: homeAbbr, score: homeScore },
        away: { abbr: awayAbbr, score: awayScore }
      };
    }).filter(Boolean);

    return games.filter(g => g.isToday);
  } catch (err) {
    console.error("Error fetching NHL:", err && err.message);
    return [];
  }
}

async function fetchAllScoreboards() {
  try {
    const [cfbGames, nhlGames] = await Promise.all([fetchCFB(), fetchNHL()]);
    const combined = [...cfbGames, ...nhlGames];
    const newPayload = { updatedAt: Date.now(), games: combined, cfbCount: cfbGames.length, nhlCount: nhlGames.length };
    const changed = JSON.stringify(newPayload) !== JSON.stringify(latestData);
    latestData = newPayload;
    if (changed) {
      const dataString = JSON.stringify(latestData);
      sseClients.forEach(res => {
        try { res.write(`data: ${dataString}\n\n`); } catch (e) {}
      });
    }
  } catch (err) {
    console.error("Error fetching scoreboards:", err && err.message);
  }
}

setInterval(fetchAllScoreboards, POLL_INTERVAL_MS);
fetchAllScoreboards();

app.get("/api/scores", (req, res) => res.json(latestData));

app.get("/scores/stream", (req, res) => {
  res.set({ "Content-Type": "text/event-stream", "Cache-Control": "no-cache", Connection: "keep-alive" });
  res.flushHeaders();
  res.write(`data: ${JSON.stringify(latestData)}\n\n`);
  sseClients.push(res);
  req.on("close", () => { sseClients = sseClients.filter(r => r !== res); });
});

app.get("/health", (req, res) => res.send("ok"));
app.get("/", (req, res) => res.redirect("/overlay"));

const PORT = process.env.PORT || 3000;
app.listen(PORT, () => console.log(`CFB+NHL ticker server running on http://localhost:${PORT} (overlay: /overlay)`));
'@
Set-Content -Path ".\server.js" -Value $server -Encoding UTF8

# public/overlay.html
$overlay = @'
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>CFB + NHL Ticker Overlay</title>
  <link rel="stylesheet" href="/styles.css">
</head>
<body>
  <div id="ticker-area" class="ticker-area" aria-hidden="true">
    <div class="overlay-left">
      <img id="overlay-logo" src="/logo.png" alt="Logo" />
    </div>

    <div id="ticker-wrapper" class="ticker-wrapper">
      <div id="ticker" class="ticker">
        <div id="ticker-content" class="ticker-content">
          <span class="ticker-item">Loading Top 25 CFB & NHL games...</span>
        </div>
      </div>
    </div>

    <div class="overlay-right" aria-hidden="true">
      <div class="legend">
        <span class="legend-pill rank-pill">#</span> = Ranked (CFB)
        <span class="legend-pill rivalry-pill">RIVALRY</span>
        <span class="legend-pill league-pill">CFB / NHL</span>
      </div>
    </div>
  </div>

  <script src="/ticker.js"></script>
</body>
</html>
'@
Set-Content -Path ".\public\overlay.html" -Value $overlay -Encoding UTF8

# public/styles.css
$styles = @'
html, body { margin:0; padding:0; background:transparent; color:#fff; font-family: "Segoe UI", Roboto, Arial, sans-serif; }
.ticker-area { width:100%; height:84px; display:flex; align-items:center; justify-content:space-between; padding:8px 18px; box-sizing:border-box; pointer-events:none; }
.overlay-left { display:flex; align-items:center; margin-right:12px; }
#overlay-logo { width:64px; height:64px; object-fit:contain; }
.ticker-wrapper { flex:1 1 auto; height:100%; display:flex; align-items:center; overflow:hidden; }
.ticker { width:100%; white-space:nowrap; overflow:hidden; position:relative; }
.ticker-content { display:inline-block; will-change:transform; }
.ticker-item { display:inline-flex; align-items:center; gap:10px; margin:0 40px; padding:8px 14px; background:rgba(0,0,0,0.45); border-radius:20px; font-weight:600; font-size:20px; color:#fff; }
.league-badge { background:rgba(255,255,255,0.06); color:#fff; border-radius:8px; padding:4px 8px; font-weight:800; font-size:12px; margin-right:8px; }
.rank-bubble { background:rgba(0,123,255,0.95); color:#fff; border-radius:12px; padding:2px 8px; font-weight:800; font-size:14px; }
.rival-badge { background:linear-gradient(90deg,#ff5f6d,#ffc371); color:#111; border-radius:12px; padding:4px 8px; font-weight:800; font-size:12px; margin-left:6px; }
@keyframes scroll-left { 0% { transform: translateX(0); } 100% { transform: translateX(-50%); } }
@media (max-width:900px) { .ticker-area{height:64px;padding:6px 10px;} #overlay-logo{width:48px;height:48px;} .ticker-item{font-size:16px;margin:0 24px;padding:6px 10px;} }
'@
Set-Content -Path ".\public\styles.css" -Value $styles -Encoding UTF8

# public/ticker.js
$ticker = @'
(() => {
  const container = document.getElementById("ticker-content");
  let lastPayload = null;

  function buildItems(games) {
    if (!games || games.length === 0) return ["No Top 25 / Rivalry CFB or NHL games today"];
    return games.map(g => {
      const league = g.league || "OTHER";
      if (league === "CFB") {
        const awayRank = g.away && g.away.rank;
        const homeRank = g.home && g.home.rank;
        const away = `${awayRank ? ("#"+awayRank+" ") : ""}${g.away.abbr} ${g.away.score}`;
        const home = `${homeRank ? ("#"+homeRank+" ") : ""}${g.home.abbr} ${g.home.score}`;
        const status = g.status || "";
        const rivalry = g.isRivalry;
        return { text: `${away} - ${home}` + (status ? ` (${status})` : ""), isRivalry: rivalry, awayRank, homeRank, league: "CFB" };
      } else if (league === "NHL") {
        const away = `${g.away.abbr} ${g.away.score}`;
        const home = `${g.home.abbr} ${g.home.score}`;
        const status = g.status || "";
        return { text: `${away} - ${home}` + (status ? ` (${status})` : ""), isRivalry: false, league: "NHL" };
      } else {
        return { text: g.summary || g.name || "Game", isRivalry: g.isRivalry || false, league };
      }
    });
  }

  function render(items) {
    const frag = document.createDocumentFragment();
    function makeWrapper() { const wrapper = document.createElement("div"); wrapper.className = "items-wrapper"; return wrapper; }
    const wrapperA = makeWrapper();
    items.forEach(it => {
      const span = document.createElement("span");
      span.className = "ticker-item";
      if (it.league) {
        const lb = document.createElement("span");
        lb.className = "league-badge";
        lb.textContent = it.league === "CFB" ? "CFB" : (it.league === "NHL" ? "NHL" : it.league);
        span.appendChild(lb);
      }
      if (typeof it === "string") {
        const txt = document.createElement("span");
        txt.textContent = it;
        span.appendChild(txt);
      } else {
        if (it.awayRank || it.homeRank) {
          const rankSpan = document.createElement("span");
          rankSpan.className = "rank-bubble";
          const ranks = [];
          if (it.awayRank) ranks.push("#"+it.awayRank);
          if (it.homeRank) ranks.push("#"+it.homeRank);
          rankSpan.textContent = ranks.join("/");
          span.appendChild(rankSpan);
        }
        const textNode = document.createElement("span");
        textNode.textContent = " " + it.text;
        span.appendChild(textNode);
        if (it.isRivalry) {
          const rbd = document.createElement("span");
          rbd.className = "rival-badge";
          rbd.textContent = "RIVALRY";
          span.appendChild(rbd);
        }
      }
      wrapperA.appendChild(span);
    });
    const wrapperB = wrapperA.cloneNode(true);
    frag.appendChild(wrapperA);
    frag.appendChild(wrapperB);
    container.innerHTML = "";
    container.appendChild(frag);

    requestAnimationFrame(() => {
      const totalWidth = container.scrollWidth;
      const speed = 140;
      const duration = Math.max(8, totalWidth / speed);
      container.style.animation = `scroll-left ${duration}s linear infinite`;
      const styleId = "ticker-dyn-style";
      let dyn = document.getElementById(styleId);
      const shift = totalWidth / 2;
      const keyframes = `
        @keyframes scroll-left {
          0% { transform: translateX(0); }
          100% { transform: translateX(-${shift}px); }
        }
      `;
      if (!dyn) { dyn = document.createElement("style"); dyn.id = styleId; document.head.appendChild(dyn); }
      dyn.textContent = keyframes;
    });
  }

  function setFromPayload(payload) {
    if (!payload) return;
    const key = JSON.stringify(payload);
    if (key === lastPayload) return;
    lastPayload = key;
    const items = buildItems(payload.games);
    render(items);
  }

  function connectSSE() {
    const url = "/scores/stream";
    const es = new EventSource(url);
    es.onmessage = (e) => { try { const data = JSON.parse(e.data); setFromPayload(data); } catch (err) { console.warn("Invalid SSE data", err); } };
    es.onerror = (err) => { console.warn("SSE error, retrying in 5s", err); es.close(); setTimeout(connectSSE, 5000); };
  }

  async function initialFetch() {
    try {
      const res = await fetch("/api/scores");
      if (!res.ok) return;
      const json = await res.json();
      setFromPayload(json);
    } catch (err) { console.warn("Initial fetch error", err); }
  }

  initialFetch();
  connectSSE();
})();
'@
Set-Content -Path ".\public\ticker.js" -Value $ticker -Encoding UTF8

# README.md
$readme = @'
# Live CFB + NHL Ticker Overlay

This project shows:
- College Football: today's Top 25 matchups and configured rivalry games.
- NHL: today's NHL games.

Run locally:
1) npm install
2) npm start
Open http://localhost:3000/overlay in your browser (use as Browser Source in OBS and enable transparency).
'@
Set-Content -Path ".\README.md" -Value $readme -Encoding UTF8

# .gitignore
$gi = @'
node_modules
.env
.DS_Store
'@
Set-Content -Path ".\.gitignore" -Value $gi -Encoding UTF8

# Dockerfile
$docker = @'
FROM node:18-alpine
WORKDIR /app
COPY package.json package-lock.json* ./
RUN npm install --production
COPY . .
EXPOSE 3000
CMD ["node", "server.js"]
'@
Set-Content -Path ".\Dockerfile" -Value $docker -Encoding UTF8

Write-Host "Created: package.json, server.js, public\overlay.html, public\styles.css, public\ticker.js, README.md, .gitignore, Dockerfile"