/* Secret Santa, the admin's part (README, Secret Santa): on the
   Commissioner page's People tab, for the admin only. Draw a round's Secret
   Santa among everyone who played a round (or a dry run that tells only
   you), reveal it after voting, take someone out, or throw a draw away.

   The admin never sees who has whom here: a draw answers how many, and the
   pairs are sealed by the santa Edge Function. Each giver sees their own on
   Home; everyone sees them all once a draw is revealed. */
(function () {
  "use strict";

  function $(id) { return document.getElementById(id); }
  function api() { return PFML.api; }
  function esc(s) {
    return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  }
  function errText(err) { return (err && err.message) || String(err); }
  function ask(anchor, text, yes) {
    return window.PFMLAsk ? window.PFMLAsk(anchor, text, yes) : Promise.resolve(window.confirm(text));
  }
  function when(iso) {
    return new Date(iso).toLocaleDateString(undefined, { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" });
  }
  function slug(text) { return String(text).toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "").slice(0, 20); }

  var state = { season: null, rounds: [], people: {} };

  function say(text, good) {
    var m = $("cmSantaMsg");
    m.textContent = text;
    m.className = "sub-msg" + (good ? " is-good" : " is-error");
    m.hidden = !text;
  }

  // who played a round: the players with a track in it, from the season's data
  function playersOf(roundId) {
    var r = state.rounds.filter(function (x) { return x.id === roundId; })[0];
    var ids = {};
    (r ? r.songs : []).forEach(function (s) { if (s.submitterId) ids[s.submitterId] = true; });
    return Object.keys(ids);
  }

  function render() {
    var box = $("cmSanta");
    var rounds = state.rounds.slice().reverse();
    var next = state.rounds.length + 2;
    box.innerHTML = "<h2>Secret Santa</h2>" +
      '<p class="block-note">Only you see this, and only how many: who has whom is sealed, and each player sees just their own, on Home. ' +
      "Everyone in a draw is told in their inbox, by notification and by email, without the name. After voting, Reveal shows everyone who had whom.</p>" +
      '<form class="sub-form" id="cmSantaForm" novalidate>' +
        '<label class="sub-label" for="cmSantaLabel">Which round it&rsquo;s for</label>' +
        '<input class="sub-input" id="cmSantaLabel" name="label" maxlength="80" value="Round ' + next + '">' +
        '<label class="sub-label" for="cmSantaFrom">Who&rsquo;s in</label>' +
        '<select class="sub-input" id="cmSantaFrom" name="from">' + rounds.map(function (r, i) {
          return '<option value="' + esc(r.id) + '"' + (i ? "" : " selected") + ">Everyone who played Round " + (state.rounds.indexOf(r) + 1) +
            ": " + esc(r.name) + " (" + playersOf(r.id).length + ")</option>";
        }).join("") + "</select>" +
        '<label class="cm-check"><input type="checkbox" name="dry" checked> Dry run: tell only me, and show it only to me</label>' +
        '<div class="sub-actions"><button type="submit" class="sub-btn">Draw</button></div>' +
      "</form>" +
      '<p class="sub-msg" id="cmSantaMsg" role="status" hidden></p>' +
      '<ul class="cn-santa" id="cmSantaDraws"></ul>';
    box.hidden = false;
    renderDraws();
  }

  // Email again (asked 2026-11-30, after Resend refused 9 of Round 13's 19
  // emails): the admin ticks who didn't get theirs, from Resend's own list,
  // and only they're emailed. Nobody is ticked to start, and it asks first,
  // so nobody gets two by accident.
  function againPicker(names) {
    return '<details class="cm-people-pick cn-santa-again"><summary>Email again&hellip;</summary>' +
      '<p class="block-note">Tick only who didn&rsquo;t get the email: they get it once more, and nobody else does.</p>' +
      '<div class="cm-checks">' + names.map(function (p) {
        return '<label class="cm-check"><input type="checkbox" name="again" value="' + esc(p.competitorId) + '"><span>' + esc(p.name) + "</span></label>";
      }).join("") + "</div>" +
      '<div class="sub-actions"><button type="button" class="sub-btn sub-btn-small" data-act="email">Email the ones ticked</button></div></details>';
  }

  function renderDraws() {
    api().santaDraws().then(function (draws) {
      var names = Object.keys(state.people).map(function (u) { return state.people[u]; })
        .sort(function (a, b) { return a.name.localeCompare(b.name); });
      $("cmSantaDraws").innerHTML = draws.map(function (d) {
        return '<li data-draw="' + esc(d.id) + '" data-label="' + esc(d.label) + '"><span><b>' + esc(d.label) + "</b>" +
            (d.dry_run ? ' <span class="cn-santa-dry">dry run</span>' : "") + " <small>" + d.players + " players &middot; drawn " + esc(when(d.drawn_at)) +
            (d.revealed_at ? " &middot; revealed " + esc(when(d.revealed_at)) : "") + "</small></span>" +
          '<span class="sub-actions">' +
            (d.revealed_at ? "" : '<button type="button" class="sub-btn sub-btn-small" data-act="reveal">Reveal</button>' +
              '<select class="sub-input cn-santa-out" aria-label="Take someone out of ' + esc(d.label) + '"><option value="">Take someone out&hellip;</option>' +
                names.map(function (p) { return '<option value="' + esc(p.competitorId) + '">' + esc(p.name) + "</option>"; }).join("") + "</select>") +
            '<button type="button" class="sub-btn sub-btn-quiet sub-btn-small" data-act="wipe">Throw away</button>' +
          "</span>" + (d.revealed_at ? "" : againPicker(names)) + "</li>";
      }).join("");
    }).catch(function (err) { say(errText(err)); });
  }

  function onDraw(ev) {
    ev.preventDefault();
    var form = ev.target, b = form.querySelector("button");
    var label = form.elements.label.value.trim(), dry = form.elements.dry.checked;
    var players = playersOf(form.elements.from.value);
    if (!label) { say("Say which round it’s for."); return; }
    if (players.length < 3) { say("A draw needs at least 3 players."); return; }
    var id = (state.season + "-" + slug(label) + (dry ? "-dry-" + Date.now().toString(36) : "")).slice(0, 40);
    ask(b, dry
      ? "Draw a dry run for " + label + " among " + players.length + " players? Only you are told, and only you see it."
      : "Draw " + label + " among " + players.length + " players? Each of them is told at once, by email too. This can’t be quietly undone.",
      dry ? "Draw the dry run" : "Draw and tell everyone").then(function (yes) {
      if (!yes) return;
      b.disabled = true;
      say("");
      api().santa("draw", { draw: id, label: label, players: players, dry: dry }).then(function (res) {
        say("Drawn: " + res.players + " players, " + res.emailed + " of " + res.asked + " emailed." +
          (dry ? " See yours on Home." : ""), true);
        renderDraws();
      }).catch(function (err) { say(errText(err)); }).then(function () { b.disabled = false; });
    });
  }

  function onList(ev) {
    var li = ev.target.closest("[data-draw]");
    if (!li) return;
    var id = li.getAttribute("data-draw"), label = li.getAttribute("data-label");
    var b = ev.target.closest("[data-act]");
    if (ev.type === "change" && ev.target.classList.contains("cn-santa-out")) {
      var sel = ev.target, who = sel.options[sel.selectedIndex].text, player = sel.value;
      if (!player) return;
      ask(sel, "Take " + who + " out of " + label + "? Whoever had them takes their pick instead, and is told it changed.", "Take them out").then(function (yes) {
        if (!yes) { sel.value = ""; return; }
        api().santa("takeout", { draw: id, player: player }).then(function (res) {
          say(who + " is out: " + res.players + " players left.", true);
          renderDraws();
        }).catch(function (err) { sel.value = ""; say(errText(err)); });
      });
      return;
    }
    if (!b || ev.type !== "click") return;
    var act = b.getAttribute("data-act");
    if (act === "email") { emailAgain(li, b, id, label); return; }
    var text = act === "reveal"
      ? "Reveal " + label + "? Every member can then see who had whom, for two weeks."
      : "Throw " + label + " away? Its pairs and its inbox notes go, and can’t come back.";
    ask(b, text, act === "reveal" ? "Reveal it" : "Throw it away").then(function (yes) {
      if (!yes) return;
      b.disabled = true;
      (act === "reveal" ? api().santaReveal(id) : api().santaWipe(id)).then(function () {
        say(act === "reveal" ? label + " is revealed." : label + " is gone.", true);
        renderDraws();
      }).catch(function (err) { b.disabled = false; say(errText(err)); });
    });
  }

  function emailAgain(li, b, id, label) {
    var ticked = Array.prototype.filter.call(li.querySelectorAll('input[name="again"]'), function (x) { return x.checked; });
    if (!ticked.length) { say("Tick who to email first."); return; }
    var n = ticked.length;
    ask(b, "Email " + n + " " + (n === 1 ? "player" : "players") + " again about " + label + "? Only the " +
      (n === 1 ? "one" : n) + " ticked " + (n === 1 ? "gets it" : "get it") + ".", n === 1 ? "Email them" : "Email these " + n).then(function (yes) {
      if (!yes) return;
      b.disabled = true;
      say("");
      api().santa("email", { draw: id, players: ticked.map(function (x) { return x.value; }) }).then(function (res) {
        // unticked at once, so a second tap can't send them another
        ticked.forEach(function (x) { x.checked = false; });
        var off = res.picked - res.asked;
        say("Emailed " + res.emailed + " of " + res.asked + "." +
          (off ? " " + off + " ticked " + (off === 1 ? "isn’t" : "aren’t") + " in " + label + ", so " + (off === 1 ? "wasn’t" : "weren’t") + " emailed." : ""),
          res.emailed === res.asked);
      }).catch(function (err) { say(errText(err)); }).then(function () { b.disabled = false; });
    });
  }

  function boot() {
    var box = $("cmSanta");
    if (!box || !PFML.member || PFML.member.role !== "admin" || typeof PFML.api.santaDraws !== "function") return;
    box.addEventListener("submit", onDraw);
    box.addEventListener("click", onList);
    box.addEventListener("change", onList);
    PFML.loadJSON("index.json").then(function (index) {
      state.season = index.currentSeason;
      return Promise.all([PFML.loadJSON(index.currentSeason + ".json"), PFML.api.people()]);
    }).then(function (res) {
      state.rounds = res[0].rounds || [];
      state.people = res[1] || {};
      render();
    }).catch(function (err) { console.error(err); });
  }

  PFML.ready.then(boot);
})();
