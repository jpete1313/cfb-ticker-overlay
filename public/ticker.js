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
