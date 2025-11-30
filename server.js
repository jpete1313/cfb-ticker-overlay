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
