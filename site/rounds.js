/* PFML — rounds.

   Two views:

   1. renderList(): on a season page, inside the collapsed "Results by round"
      bar under the leaderboard, one card per round (newest first) that
      links to that round's own page.

   2. renderRoundPage(): round?s=<season key>&r=<round id>. The whole
      round on its own full-width page, modelled on how Music League itself
      shows a finished round: a card per track with its album art, place,
      points and voter count, who submitted it, then every voter's points
      and comment. Comments carry the member layer: up/down votes,
      reactions and replies.

   Track and vote data comes from the season JSON; album art is an optional
   "art" URL per track (cached by scripts/publish.py). The member layer
   comes from the comment_* tables through window.PFML.api (auth.js).
   Comments are keyed "<round id>|<spotify uri>|<voter id>", the id build.py
   writes on each one. Avatars, reaction glyphs and "3h ago" times come
   from account.js, so they match the header and profiles. */

(function () {
  "use strict";
  var esc = window.PFML.esc;   // the one copy, in account.js

  var PFML = window.PFML;
  var avatar = PFML.avatar, reactionGlyph = PFML.reactionGlyph, when = PFML.when,
      translationHtml = PFML.translationHtml;

  // The 6 reactions PFML has offered since the feature shipped, stored by
  // name (account.js has the names' glyphs). They're the one-tap "quick"
  // row in the picker, so they keep storing the same value and count
  // together with every earlier reaction of the same kind. Anything picked
  // from the searchable grid is stored as the emoji character itself (see
  // site/emoji-data.js) rather than needing a name for it.
  var LEGACY_REACT_ORDER = ["fire", "laugh", "hundred", "eyes", "grimace", "heart"];

  var state = {
    host: null,            // element holding the round page's tracks
    roundId: null,         // the round on this page
    names: {},             // competitor id -> name
    social: null,          // { votes, reactions, replies }, each grouped by comment id
    people: null,          // member user_id -> { name }
    threads: {},           // comment id -> reply thread open
    drafts: {},            // comment id -> unsent reply text, kept across redraws
    picker: null,          // comment id with the reaction picker open
    pickerMore: false,     // that picker showing the full "More" panel, not just the quick row
    emojiGroup: 0,         // category the "More" panel shows when nothing's searched
    index: {},             // comment id -> vote row
    filters: null,         // { by, from }: whose tracks and whose comments show (filtersFor)
    busy: false
  };

  /* ---- small helpers ---- */

  // "3 tracks": the number and its noun. (app.js's plural() is the noun alone.)
  function counted(n, one, many) { return n + " " + (n === 1 ? one : (many || one + "s")); }
  function api() { return PFML.api; }
  function me() { return api().me(); }
  function isAdmin() { return PFML.member.role === "admin"; }
  function cssEscape(s) { return window.CSS && CSS.escape ? CSS.escape(s) : String(s).replace(/["\\]/g, "\\$&"); }

  function ordinal(n) {
    var s = ["th", "st", "nd", "rd"], v = n % 100;
    return n + (s[(v - 20) % 10] || s[v] || s[0]);
  }

  function dateOf(iso) {
    var d = new Date(iso);
    return isNaN(d.getTime()) ? "" : d.toLocaleDateString("en-US", { month: "short", day: "numeric", year: "numeric" });
  }

  function groupBy(rows) {
    var out = {};
    rows.forEach(function (r) { (out[r.comment_id] = out[r.comment_id] || []).push(r); });
    return out;
  }

  function artHtml(url, cls) {
    return url
      ? '<img class="' + cls + '" src="' + esc(url) + '" alt="" loading="lazy" referrerpolicy="no-referrer">'
      : '<span class="' + cls + ' is-empty" aria-hidden="true">&#9835;</span>';
  }

  function winners(r) { return r.songs.filter(function (s) { return s.place === 1; }); }

  function roundStatus(r) {
    if (!r.songs.length) return "Prompt posted, no submissions yet";
    if (!r.hasVotingActivity) return "Submissions in, voting hasn\u2019t started";
    return null;
  }

  function roundCounts(r) {
    var votes = 0, comments = 0;
    r.songs.forEach(function (s) { votes += (s.votes || []).length; comments += (s.comments || []).length; });
    return { tracks: r.songs.length, votes: votes, comments: comments };
  }

  function roundUrl(seasonKey, roundId) {
    return "round?s=" + encodeURIComponent(seasonKey) + "&r=" + encodeURIComponent(roundId);
  }

  /* ---- the recap: a finished round in a few lines ---- */

  // The first song with the most of something, by place; null when nobody
  // has any. Each line is {label, html}.
  function mostOf(songs, count) {
    var best = null;
    songs.slice().sort(function (a, b) { return (a.place || 99) - (b.place || 99); }).forEach(function (s) {
      if (count(s) > 0 && (!best || count(s) > count(best))) best = s;
    });
    return best;
  }

  function recapLines(r, names) {
    var lines = [], top = winners(r);
    if (top.length === 1) {
      var w = top[0];
      lines.push({ label: "Winner",
        html: "<b>" + esc(w.title) + "</b> (" + esc(w.artistText) + "), sent by " + personLink(w.submitterId, w.submitterName) +
          ": " + w.points + " pts" + (r.margin ? ", won by " + counted(r.margin, "point") : "") });
    } else if (top.length > 1) {
      lines.push({ label: "Winner",
        html: "a tie at " + top[0].points + " pts: " + top.map(function (s) { return "<b>" + esc(s.title) + "</b> by " + personLink(s.submitterId, s.submitterName); }).join(" and ") });
    }
    // Writer's Pick: who the prompt's own writer gave the most (build.py's
    // writersPick; a duo's points added together, a tie shared).
    var wp = r.writersPick;
    if (wp && r.promptBy) {
      var picked = wp.people.map(function (p) { return personLink(p.id, p.name); });
      var writers = r.promptBy.people.map(function (p) { return personLink(p.id, p.name); }).join(" &amp; ");
      lines.push({ label: "Writer’s Pick",
        html: (picked.length === 1 ? picked[0] + ", " + wp.points + " pts"
          : "shared by " + picked.slice(0, -1).join(", ") + " and " + picked[picked.length - 1] + ", " + wp.points + " pts each") +
          " from " + writers + ", who wrote the prompt" });
    }
    var talked = mostOf(r.songs, function (s) { return (s.comments || []).length; });
    if (talked && talked.comments.length >= 2) {
      lines.push({ label: "Most talked about",
        html: "<b>" + esc(talked.title) + "</b>, " + counted(talked.comments.length, "comment") });
    }
    var voters = {};
    r.songs.forEach(function (s) { (s.votes || []).forEach(function (v) { voters[v[0]] = true; }); });
    var broad = mostOf(r.songs, function (s) { return (s.votes || []).length; });
    if (broad) {
      lines.push({ label: "Broadest support",
        html: "<b>" + esc(broad.title) + "</b>, points from " + broad.votes.length + " of " + Object.keys(voters).length + " voters" });
    }
    var bet = null;
    r.songs.forEach(function (s) { (s.votes || []).forEach(function (v) { if (!bet || v[1] > bet.points) bet = { voter: v[0], points: v[1], song: s }; }); });
    if (bet) {
      lines.push({ label: "Biggest bet",
        html: personLink(bet.voter, names[bet.voter] || "Someone") + " gave " + bet.points + " pts to <b>" + esc(bet.song.title) + "</b>" });
    }
    return lines;
  }

  function recapHtml(lines) {
    if (!lines.length) return "";
    return '<div class="rp-recap"><h2>Recap</h2><dl>' +
      lines.map(function (l) { return "<div><dt>" + esc(l.label) + "</dt><dd>" + l.html + "</dd></div>"; }).join("") + "</dl></div>";
  }

  /* =====================================================================
     1. Season page: the list of rounds
     ===================================================================== */

  // Who wrote the round's prompt (build.py's promptBy, README Prompt
  // writers), on the round's tile: plain names, since the tile is itself a
  // link. Nothing when nobody has worked it out.
  function promptByLine(r) {
    var by = r.promptBy;
    if (!by || !by.people || !by.people.length) return "";
    var names = by.people.map(function (p) { return "<b>" + esc(p.name) + "</b>"; });
    return '<span class="rl-by">Prompt by ' + (names.length > 1 ? names.slice(0, -1).join(", ") + " &amp; " + names[names.length - 1] : names[0]) +
      (by.commissioner ? ' <span class="rl-commish">Commissioner</span>' : "") + "</span>";
  }

  function renderList(host, d, opts) {
    opts = opts || {};
    var selected = opts.selected || [];
    host.innerHTML = "";
    if (opts.filterTag) opts.filterTag(host);

    var numbered = d.rounds.map(function (r, i) { return { r: r, n: i + 1 }; });
    var shown = !selected.length ? numbered : numbered.filter(function (x) {
      return x.r.songs.some(function (s) { return selected.indexOf(s.submitterId) !== -1; });
    });

    var count = document.getElementById("rrCount");
    if (count) count.textContent = selected.length ? shown.length + " of " + counted(d.rounds.length, "round") : counted(d.rounds.length, "round");
    renderPreview(shown);

    if (!d.rounds.length) { host.insertAdjacentHTML("beforeend", '<div class="empty">No rounds posted yet this season.</div>'); return; }
    if (!shown.length) { host.insertAdjacentHTML("beforeend", '<div class="empty">No rounds involve this selection.</div>'); return; }

    host.insertAdjacentHTML("beforeend", '<div class="rl">' + shown.slice().reverse().map(function (x) {
      var r = x.r, status = roundStatus(r), c = roundCounts(r), top = winners(r);
      var sub = status ? esc(status)
        : top.length > 1 ? "Tied: " + top.map(function (s) { return "<b>" + esc(s.submitterName) + "</b>"; }).join(" &amp; ")
        : top.length ? "<b>" + esc(top[0].submitterName) + "</b> won with " + esc(top[0].title) : "";
      return '<a class="rl-card" href="' + roundUrl(d.key, r.id) + '">' +
        artHtml(top[0] && top[0].art, "rl-art") +
        '<span class="rl-text"><span class="rl-num">Round ' + x.n + (r.startedAt ? " &middot; " + esc(dateOf(r.startedAt)) : "") + "</span>" +
        '<span class="rl-name">' + esc(r.name) + "</span>" +
        promptByLine(r) +
        (sub ? '<span class="rl-sub">' + sub + "</span>" : "") +
        (status ? "" : '<span class="rl-counts">' + counted(c.tracks, "track") + " &middot; " + counted(c.votes, "vote") + " &middot; " + counted(c.comments, "comment") + "</span>") +
        '</span><span class="rl-go" aria-hidden="true">&rarr;</span></a>';
    }).join("") + "</div>");
  }

  // What the collapsed bar shows, so the section reads as worth opening
  // before anyone opens it: the newest round (of those listed) and its
  // winner, and the winning album art of the newest three.
  function renderPreview(shown) {
    var latestEl = document.getElementById("rrLatest");
    var artEl = document.getElementById("rrArt");
    var newest = shown.slice(-3).reverse();
    if (latestEl) {
      var x = newest[0];
      if (!x) latestEl.textContent = "";
      else {
        var status = roundStatus(x.r), top = winners(x.r);
        latestEl.innerHTML = "Latest: <b>" + esc(x.r.name) + "</b>" +
          (status ? " &middot; " + esc(status)
            : top.length > 1 ? " &middot; tied between " + top.map(function (s) { return esc(s.submitterName); }).join(" &amp; ")
            : top.length ? " &middot; won by " + esc(top[0].submitterName) : "");
      }
    }
    if (artEl) {
      artEl.innerHTML = newest.map(function (x) { var w = winners(x.r)[0]; return artHtml(w && w.art, "rr-thumb"); }).join("");
      artEl.hidden = !newest.length;
    }
  }

  /* =====================================================================
     2. The round page
     ===================================================================== */

  /* ---- the voters on one track: every vote, then comment-only rows ---- */

  function voteRows(song) {
    var byVoter = {};
    (song.comments || []).forEach(function (c) { byVoter[c.voterId] = c; });
    var seen = {};
    var rows = (song.votes || []).map(function (v) {
      seen[v[0]] = true;
      return { voterId: v[0], name: state.names[v[0]] || (byVoter[v[0]] && byVoter[v[0]].voterName) || "Unknown",
               points: v[1], comment: byVoter[v[0]] || null };
    });
    (song.comments || []).forEach(function (c) {
      if (!seen[c.voterId]) rows.push({ voterId: c.voterId, name: state.names[c.voterId] || c.voterName || "Unknown", points: 0, comment: c });
    });
    rows.sort(function (a, b) {
      if ((a.points === 0) !== (b.points === 0)) return a.points === 0 ? 1 : -1;   // comment-only last
      return b.points - a.points || a.name.localeCompare(b.name);
    });
    rows.forEach(function (row) { if (row.comment) state.index[row.comment.id] = row; });
    return rows;
  }

  /* ---- member layer for one comment ---- */

  function votesFor(id) {
    var rows = (state.social && state.social.votes[id]) || [];
    var up = 0, down = 0, mine = 0, uid = me();
    rows.forEach(function (v) { if (v.value > 0) up++; else down++; if (v.user_id === uid) mine = v.value; });
    return { up: up, down: down, score: up - down, mine: mine };
  }

  function reactionsFor(id) {
    var rows = (state.social && state.social.reactions[id]) || [];
    // No prototype: a reaction is any text a member stores, and one named
    // "constructor" or "__proto__" would otherwise find Object's own and
    // break the whole member layer for that round.
    var uid = me(), by = Object.create(null);
    rows.forEach(function (r) {
      var e = by[r.reaction] = by[r.reaction] || { count: 0, mine: false, who: [] };
      e.count++;
      if (r.user_id === uid) e.mine = true;
      e.who.push(memberName(r.user_id));
    });
    return by;
  }

  function repliesFor(id) { return (state.social && state.social.replies[id]) || []; }
  function memberName(uid) { return (state.people && state.people[uid] && state.people[uid].name) || "A member"; }

  // A plain outline face, drawn as SVG rather than relying on a Unicode
  // emoji character: a smiley text glyph (previously "+☺") rendered
  // through each device's own emoji font, which on iOS/Android is a full
  // colour "yellow face", not the flat 2D icon it looked like on desktop.
  // currentColor keeps it in step with the button's own text colour.
  var ADD_REACTION_ICON =
    '<svg class="cm-add-icon" viewBox="0 0 20 20" width="15" height="15" aria-hidden="true" focusable="false">' +
    '<circle cx="8.4" cy="8.4" r="6.9" fill="none" stroke="currentColor" stroke-width="1.5"/>' +
    '<circle cx="6.1" cy="7" r="1" fill="currentColor"/><circle cx="10.7" cy="7" r="1" fill="currentColor"/>' +
    '<path d="M5.6 10.2c.9 1.3 2.2 1.9 2.8 1.9s1.9-.6 2.8-1.9" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/>' +
    '<circle cx="15.3" cy="15.3" r="3.7" fill="var(--card)" stroke="currentColor" stroke-width="1.3"/>' +
    '<path d="M15.3 13.5v3.6M13.5 15.3h3.6" stroke="currentColor" stroke-width="1.3" stroke-linecap="round"/>' +
    "</svg>";

  // A speech bubble for the replies pill, and a paper plane for sending:
  // drawn, like ADD_REACTION_ICON, so they match on every device.
  var REPLY_ICON =
    '<svg class="cm-reply-icon" viewBox="0 0 20 20" width="15" height="15" aria-hidden="true" focusable="false">' +
    '<path d="M4.5 3.5h11a2 2 0 0 1 2 2v6.5a2 2 0 0 1-2 2H9l-3.8 3v-3H4.5a2 2 0 0 1-2-2V5.5a2 2 0 0 1 2-2z" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"/>' +
    "</svg>";
  var SEND_ICON =
    '<svg viewBox="0 0 20 20" width="16" height="16" aria-hidden="true" focusable="false">' +
    '<path d="M3 10 17 3.5 13.5 17l-3.2-5.3z M10.3 11.7 17 3.5" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linejoin="round" stroke-linecap="round"/>' +
    "</svg>";

  // A person's name as a link to their profile, looking exactly like the
  // text it replaces (.plink inherits colour and weight, no underline).
  function personLink(id, name) {
    if (!id) return "<span>" + esc(name) + "</span>";
    return '<a class="plink" href="profile?p=' + encodeURIComponent(id) + '">' + esc(name) + "</a>";
  }

  // Every emoji beyond the 6 quick ones, for the "More" panel.
  // site/emoji-data.js (script tag, not a fetch: no request at open time)
  // sets these; empty arrays if it somehow didn't load, so the panel
  // still offers the 6 quick ones rather than breaking.
  function emojiData() { return window.PFML_EMOJI_DATA || []; }
  function emojiGroups() { return window.PFML_EMOJI_GROUPS || []; }

  // The 6 quick reactions are left out of emoji-data.js (they're stored by
  // name), so they're put back here, at the front of the category they
  // belong to, so browsing Smileys still shows 😂 and a search for "fire"
  // still finds 🔥, storing the same old name the quick row does.
  var LEGACY_META = { fire: ["fire", "Travel & Places"], laugh: ["face with tears of joy", "Smileys & Emotion"],
                      hundred: ["hundred points", "Symbols"], eyes: ["eyes", "People & Body"],
                      grimace: ["grimacing face", "Smileys & Emotion"], heart: ["red heart", "Smileys & Emotion"] };

  // One entry per emoji, built on first use of the "More" panel, never at
  // page load or when the quick row opens:
  // { glyph, value (what's stored), name, lower, words, group }.
  var emojiIndexCache = null;
  function emojiIndex() {
    if (emojiIndexCache) return emojiIndexCache;
    function entry(glyph, value, name, group) {
      var lower = name.toLowerCase();
      return { glyph: glyph, value: value, name: name, lower: lower, words: lower.split(/[\s:,.’'()-]+/), group: group };
    }
    var groups = emojiGroups(), legacy = [];
    LEGACY_REACT_ORDER.forEach(function (k) {
      var g = groups.indexOf(LEGACY_META[k][1]);
      if (g === -1) return;
      var e = entry(esc(reactionGlyph(k)), k, LEGACY_META[k][0], g);
      e.words.push(k);   // PFML's own name for it too, so "laugh" finds 😂
      legacy.push(e);
    });
    var rest = emojiData().map(function (row) { return entry(row[0], row[0], row[1], row[2]); });
    emojiIndexCache = [];
    groups.forEach(function (_, g) {
      legacy.concat(rest).forEach(function (e) { if (e.group === g) emojiIndexCache.push(e); });
    });
    return emojiIndexCache;
  }

  // Ranked name search: the whole name first; then names that start with
  // the query or contain every word typed as a whole word; then every word
  // typed matching the start of a word ("red h" finds "red heart"); then
  // anywhere in the name. Within a rank the shortest name comes first, so
  // "heart" leads with red heart rather than "heart with arrow".
  var SEARCH_LIMIT = 150;
  var FIRST_SCREEN = 64;   // a few rows more than the grid shows at once
  function searchEmoji(query) {
    var terms = query.split(/\s+/).filter(Boolean), ranked = [];
    function everyTerm(words, test) {
      return terms.every(function (t) { return words.some(function (w) { return test(w, t); }); });
    }
    function isWord(w, t) { return w === t; }
    function startsWord(w, t) { return w.indexOf(t) === 0; }
    emojiIndex().forEach(function (e, pos) {
      var rank;
      if (e.lower === query) rank = 0;
      else if (e.lower.indexOf(query) === 0 || everyTerm(e.words, isWord)) rank = 1;
      else if (everyTerm(e.words, startsWord)) rank = 2;
      else if (terms.every(function (t) { return e.lower.indexOf(t) !== -1; })) rank = 3;
      else return;
      ranked.push({ e: e, rank: rank, pos: pos });
    });
    ranked.sort(function (a, b) { return a.rank - b.rank || a.e.name.length - b.e.name.length || a.pos - b.pos; });
    return ranked.map(function (x) { return x.e; });
  }

  // What tapping "add a reaction" opens: the 6 quick reactions and "More",
  // nothing else. The full set used to be built here on every open, all
  // ~1,900 buttons, which took about a second (measured, desktop Chrome).
  function quickPickerHtml(reacts) {
    var quick = LEGACY_REACT_ORDER.map(function (k) {
      var on = reacts[k] && reacts[k].mine;
      return '<button type="button" class="cm-pick' + (on ? " is-on" : "") + '" data-act="react" data-r="' + k +
        '" aria-label="' + k + '" aria-pressed="' + !!on + '">' + esc(reactionGlyph(k)) + "</button>";
    }).join("");
    return '<div class="cm-picker" role="dialog" aria-label="Add a reaction">' +
      '<div class="cm-picker-quick">' + quick +
        '<button type="button" class="cm-more" data-act="more" aria-label="More emoji">More</button>' +
      "</div></div>";
  }

  // The "More" panel's frame. Its grid starts empty and is filled by
  // fillEmojiGrid() with one category, or the search matches, at a time.
  function morePickerHtml(c) {
    var tabs = emojiGroups().map(function (name, g) {
      var first = emojiIndex().filter(function (e) { return e.group === g; })[0];
      return '<button type="button" class="cm-emoji-tab" data-act="emoji-group" data-g="' + g + '" title="' + esc(name) +
        '" aria-label="' + esc(name) + '" aria-pressed="false">' + (first ? first.glyph : "") + "</button>";
    }).join("");
    // Its own close button: on a phone this is a bottom sheet that covers
    // the comment it belongs to, "add a reaction" button included, so
    // without it the only way out would be picking one.
    return '<div class="cm-picker is-more" role="dialog" aria-label="Choose an emoji">' +
      '<div class="cm-picker-head">' +
        '<label class="cm-sr" for="es-' + esc(c.id) + '">Search emoji</label>' +
        '<input type="search" id="es-' + esc(c.id) + '" class="cm-emoji-search" placeholder="Search emoji" enterkeyhint="search" ' +
          'autocomplete="off" autocorrect="off" autocapitalize="off" spellcheck="false">' +
        '<button type="button" class="cm-picker-close" data-act="picker" aria-label="Close">&times;</button>' +
      "</div>" +
      (tabs ? '<div class="cm-emoji-tabs">' + tabs + "</div>" : "") +
      '<p class="cm-emoji-caption" aria-live="polite"></p>' +
      '<div class="cm-emoji-grid"></div>' +
    "</div>";
  }

  // Draws the panel's grid: the search matches if there's a query, else
  // the current category. Only the grid (and caption, tab states) is
  // rewritten, never the search box, so it keeps focus and its cursor.
  function fillEmojiGrid(picker, id) {
    var grid = picker.querySelector(".cm-emoji-grid");
    var caption = picker.querySelector(".cm-emoji-caption");
    var input = picker.querySelector(".cm-emoji-search");
    if (!grid) return;
    var query = input ? input.value.trim().toLowerCase() : "";
    var list, text;
    if (query) {
      var found = searchEmoji(query);
      list = found.slice(0, SEARCH_LIMIT);
      text = !found.length ? "No emoji match “" + input.value.trim() + "”."
        : found.length > SEARCH_LIMIT ? "Top " + SEARCH_LIMIT + " of " + found.length + " matches"
        : counted(found.length, "match", "matches");
    } else {
      list = emojiIndex().filter(function (e) { return e.group === state.emojiGroup; });
      text = emojiGroups()[state.emojiGroup] || "";
    }
    var reacts = reactionsFor(id);
    function buttons(part) {
      return part.map(function (e) {
        var on = reacts[e.value] && reacts[e.value].mine;
        return '<button type="button" class="cm-emoji-btn' + (on ? " is-on" : "") + '" data-act="react" data-r="' + esc(e.value) +
          '" title="' + esc(e.name) + '" aria-label="' + esc(e.name) + '" aria-pressed="' + !!on + '">' + e.glyph + "</button>";
      }).join("");
    }
    // The first screenful now, the rest a moment later: the first draw of
    // a big category (People & Body has ~390) took ~260ms in one go,
    // almost all of it the browser rendering emoji glyphs for the first
    // time. A newer fill (another keystroke or tab) cancels the rest.
    var token = grid.fillToken = (grid.fillToken || 0) + 1;
    grid.innerHTML = buttons(list.slice(0, FIRST_SCREEN));
    grid.scrollTop = 0;
    if (list.length > FIRST_SCREEN) setTimeout(function () {
      if (grid.fillToken === token) grid.insertAdjacentHTML("beforeend", buttons(list.slice(FIRST_SCREEN)));
    }, 0);
    if (caption) caption.textContent = text;
    Array.prototype.forEach.call(picker.querySelectorAll(".cm-emoji-tab"), function (tab) {
      var on = !query && +tab.getAttribute("data-g") === state.emojiGroup;
      tab.classList.toggle("is-on", on);
      tab.setAttribute("aria-pressed", on);
    });
  }

  function socialHtml(c) {
    if (!state.social) return "";
    var v = votesFor(c.id), reacts = reactionsFor(c.id), replies = repliesFor(c.id);
    var open = !!state.threads[c.id], uid = me(), admin = isAdmin();

    var chips = Object.keys(reacts).sort().map(function (k) {
      var r = reacts[k];
      return '<button type="button" class="cm-chip' + (r.mine ? " is-on" : "") + '" data-act="react" data-r="' + esc(k) +
        '" title="' + esc(r.who.join(", ")) + '" aria-pressed="' + r.mine + '">' + esc(reactionGlyph(k)) + " " + r.count + "</button>";
    }).join("");
    var picker = state.picker !== c.id ? "" : state.pickerMore ? morePickerHtml(c) : quickPickerHtml(reacts);

    var thread = "";
    if (open) {
      var self = PFML.member;
      var draft = state.drafts[c.id] || "";
      thread = '<div class="cm-thread">' + replies.map(function (r) {
        var canDelete = r.user_id === uid || admin;
        var who = (state.people && state.people[r.user_id]) || {};
        return '<div class="cm-reply">' + avatar(who.competitorId, memberName(r.user_id)) +
          '<div class="cm-bubble"><div class="cm-reply-head">' + personLink(who.competitorId, memberName(r.user_id)) +
            '<span class="cm-when">' + esc(when(r.created_at)) + "</span>" +
            (canDelete ? '<button type="button" class="cm-del" data-act="delete" data-reply="' + r.id + '">Delete</button>' : "") +
          '</div><div class="cm-reply-body">' + esc(r.body) + "</div></div></div>";
      }).join("") +
        '<form class="cm-form" data-act="reply">' + avatar(self.competitorId, self.name) +
        '<div class="cm-compose">' +
          '<label class="cm-sr" for="r-' + esc(c.id) + '">Reply to ' + esc(c.voterName) + "</label>" +
          '<textarea id="r-' + esc(c.id) + '" rows="1" maxlength="2000" placeholder="Reply to ' + esc(c.voterName) + '…">' + esc(draft) + "</textarea>" +
          '<button type="submit" class="cm-send" aria-label="Send reply"' + (draft.trim() ? "" : " disabled") + ">" + SEND_ICON + "</button>" +
        "</div></form></div>";
    }

    return '<div class="cm-bar">' +
      '<span class="cm-vote" title="' + v.up + " up, " + v.down + ' down">' +
        '<button type="button" data-act="vote" data-v="1" class="' + (v.mine > 0 ? "is-on" : "") + '" aria-label="Upvote" aria-pressed="' + (v.mine > 0) + '">&#9650;</button>' +
        '<span class="cm-score">' + v.score + "</span>" +
        '<button type="button" data-act="vote" data-v="-1" class="' + (v.mine < 0 ? "is-on" : "") + '" aria-label="Downvote" aria-pressed="' + (v.mine < 0) + '">&#9660;</button>' +
      "</span>" + chips +
      '<span class="cm-add-wrap">' +
        '<button type="button" class="cm-chip cm-add" data-act="picker" aria-label="Add a reaction" aria-expanded="' + (state.picker === c.id) + '">' +
          (state.picker === c.id ? "&times;" : ADD_REACTION_ICON) + "</button>" + picker +
      "</span>" +
      '<button type="button" class="cm-chip cm-reply-btn' + (open ? " is-on" : "") + '" data-act="thread" aria-expanded="' + open + '" ' +
        'aria-label="' + (open ? "Hide replies" : replies.length ? counted(replies.length, "reply", "replies") + ", show" : "Reply") + '">' +
        REPLY_ICON + "<span>" + (replies.length ? replies.length : "Reply") + "</span></button>" +
      "</div>" + thread;
  }

  /* ---- rendering ---- */

  function pointsLabel(p) {
    if (p > 0) return "+" + p;
    if (p < 0) return "\u2212" + Math.abs(p);
    return "0";
  }

  function voteHtml(row) {
    var c = row.comment;
    return '<div class="rp-vote' + (c ? " has-comment" : "") + '" data-voter="' + esc(row.voterId) + '"' +
      (c ? ' data-id="' + esc(c.id) + '"' : "") + ">" +
      '<div class="rp-vote-head">' + avatar(row.voterId, row.name) +
      '<span class="rp-voter">' + personLink(row.voterId, row.name) + "</span>" +
      '<span class="rp-pts' + (row.points === 0 ? " is-zero" : row.points < 0 ? " is-neg" : "") + '"' +
      (row.points === 0 ? ' title="Commented without giving points"' : "") + ">" + pointsLabel(row.points) + "</span></div>" +
      (c ? '<p class="rp-comment">' + esc(c.comment) + translationHtml(c.translation) + "</p>" + socialHtml(c) : "") +
      "</div>";
  }

  function placeBadge(s, tiedPlaces) {
    if (!s.place) return "";
    var tied = tiedPlaces[s.place] > 1;
    return '<span class="rp-place' + (s.place <= 3 ? " is-" + s.place : "") + '">' +
      (s.place === 1 ? "&#9733; " : "") + ordinal(s.place) + " place" + (tied ? " &middot; tie" : "") + "</span>";
  }

  // The slim bar that stays pinned under the top bar while this track's
  // votes scroll past (see .rp-pin in style.css, and updatePins). It
  // repeats the header, so it's hidden from screen readers.
  function pinHtml(s) {
    return '<div class="rp-pin" aria-hidden="true"><div class="rp-pin-bar">' + artHtml(s.art, "rp-pin-art") +
      '<span class="rp-pin-text"><span class="rp-pin-title">' + esc(s.title) + '</span><span class="rp-pin-artist">' +
      esc(s.artistText) + "</span></span>" + '<span class="rp-pin-pts">' + pointsLabel(s.points) + "</span></div></div>";
  }

  // Shows a track's pinned bar only while it's actually stuck: its own
  // header has scrolled up under the top bar and the card hasn't ended.
  // All the measuring first, then the class changes, so a frame never
  // lays the page out more than once.
  function updatePins() {
    if (!state.host) return;
    var bar = document.querySelector(".topbar");
    var line = (bar ? bar.getBoundingClientRect().bottom : 0) + 1;
    var pins = Array.prototype.slice.call(state.host.querySelectorAll(".rp-pin"));
    var stuck = pins.map(function (pin) {
      return pin.getBoundingClientRect().top <= line && pin.parentNode.getBoundingClientRect().bottom > line;
    });
    pins.forEach(function (pin, i) { pin.classList.toggle("is-stuck", stuck[i]); });
  }

  var pinFrame = 0;
  function schedulePins() {
    if (!pinFrame) pinFrame = requestAnimationFrame(function () { pinFrame = 0; updatePins(); });
  }

  // A gift round's track (README, Gift rounds): who it was from and who it
  // was for, both linked, in place of "Submitted by".
  function giftHtml(s) {
    return "<span>From <b>" + personLink(s.submitterId, s.submitterName) + "</b></span>" +
      '<span class="rp-gift-to"><span aria-hidden="true">&rarr;</span>' + avatar(s.giftTo.id, s.giftTo.name) +
      "<span>To <b>" + personLink(s.giftTo.id, s.giftTo.name) + "</b></span></span>";
  }

  function trackHtml(s, tiedPlaces) {
    var rows = voteRows(s);
    var voters = (s.votes || []).length;
    var url = PFML.songUrl(s);
    var title = url
      ? '<a href="' + esc(url) + '" target="_blank" rel="noopener">' + esc(s.title) + "</a>"
      : esc(s.title);
    return '<article class="rp-track" id="t-' + esc(s.spotifyId || s.title) + '" data-submitter="' + esc(s.submitterId) + '">' +
      '<div class="rp-track-main">' + artHtml(s.art, "rp-art") +
        '<div class="rp-track-info">' + placeBadge(s, tiedPlaces) +
          '<h2 class="rp-title">' + title + "</h2>" +
          '<p class="rp-artist">' + esc(s.artistText) + "</p>" +
          (s.album ? '<p class="rp-album">' + esc(s.album) + "</p>" : "") +
        "</div>" +
        '<div class="rp-score"><b>' + pointsLabel(s.points) + "</b><span>" + counted(voters, "voter") + "</span></div>" +
      "</div>" +
      // a round voted on the site: its submitter didn't vote, so it scored 0,
      // or only its downvotes in a round that had them
      (s.forfeit ? '<p class="rp-forfeit">Didn\u2019t vote, so ' + (s.points < 0 ? "only its downvotes counted" : "it scored 0") +
        (s.forfeit.earned !== s.points ? " (voters gave it " + s.forfeit.earned + ")" : "") + ".</p>" : "") +
      '<div class="rp-submitter">' + avatar(s.submitterId, s.submitterName) +
        (s.giftTo ? giftHtml(s)
          : "<span>Submitted by <b>" + personLink(s.submitterId, s.submitterName) + "</b></span>") +
        (s.dailyDouble ? '<span class="dd-badge">Daily Double +' + s.dailyDouble.bonus + "</span>" : "") + "</div>" +
      (s.note ? '<p class="rp-note"><span>Their note</span>' + esc(s.note) + translationHtml(s.noteTranslation) + "</p>" : "") +
      (rows.length ? pinHtml(s) + '<div class="rp-votes">' + rows.map(voteHtml).join("") + "</div>"
                   : '<p class="rp-empty">No votes or comments on this one.</p>') +
      "</article>";
  }

  // Jump straight to any round in the season, from the top of the page:
  // faster than going back to the season and reopening Results by round,
  // especially useful once a season has many rounds.
  function roundJumpHtml(d, i) {
    var options = d.rounds.map(function (r, k) {
      var label = "Round " + (k + 1) + ": " + r.name;
      return '<option value="' + esc(r.id) + '"' + (k === i ? " selected" : "") + ">" + esc(label) + "</option>";
    }).join("");
    return '<div class="rp-jump">' +
      '<label class="cm-sr" for="rpJump">Jump to a round in ' + esc(d.label) + "</label>" +
      '<select id="rpJump" class="rp-jump-select">' + options + "</select>" +
      "</div>";
  }

  function navHtml(d, i, where) {
    var prev = d.rounds[i - 1], next = d.rounds[i + 1];
    return '<nav class="rp-nav rp-nav-' + where + '" aria-label="Other rounds">' +
      (prev ? '<a class="rp-nav-link" href="' + roundUrl(d.key, prev.id) + '">&larr; Round ' + i + '<span>' + esc(prev.name) + "</span></a>" : "<span></span>") +
      (next ? '<a class="rp-nav-link is-next" href="' + roundUrl(d.key, next.id) + '">Round ' + (i + 2) + ' &rarr;<span>' + esc(next.name) + "</span></a>" : "<span></span>") +
      "</nav>";
  }

  function renderTracks(r) {
    var songs = r.songs.slice().sort(function (a, b) { return (a.place || 99) - (b.place || 99); });
    var tiedPlaces = {};
    songs.forEach(function (s) { if (s.place) tiedPlaces[s.place] = (tiedPlaces[s.place] || 0) + 1; });
    state.index = {};
    state.host.innerHTML = songs.map(function (s) { return trackHtml(s, tiedPlaces); }).join("");
    applyFilters();
    updatePins();
  }

  /* ---- filters ---- */

  // Asked 2026-11-02: two filters over a round's tracks, which combine.
  // "Track submitted by" keeps the tracks those people sent; "Comments by"
  // keeps only those people's comments, and the tracks that have one.
  // Every name starts ticked, and every name ticked means no filter, so a
  // round opens whole. Each lists only who's in this round.
  var FILTERS = [{ key: "by", label: "Track submitted by", unit: ["track", "tracks"] },
                 { key: "from", label: "Comments by", unit: ["comment", "comments"] }];

  function filtersFor(r) {
    var by = {}, from = {};
    r.songs.forEach(function (s) {
      var p = by[s.submitterId] || (by[s.submitterId] = { id: s.submitterId, name: s.submitterName || "Unknown", count: 0 });
      p.count++;
      (s.comments || []).forEach(function (c) {
        var q = from[c.voterId] || (from[c.voterId] = { id: c.voterId, name: state.names[c.voterId] || c.voterName || "Unknown", count: 0 });
        q.count++;
      });
    });
    function filter(people) {
      var list = Object.keys(people).map(function (id) { return people[id]; })
        .sort(function (a, b) { return a.name.localeCompare(b.name); });
      var picked = {};
      list.forEach(function (p) { picked[p.id] = true; });
      return { people: list, picked: picked };
    }
    return { by: filter(by), from: filter(from) };
  }

  function pickedCount(f) { return f.people.filter(function (p) { return f.picked[p.id]; }).length; }
  function filterOn(f) { return pickedCount(f) < f.people.length; }

  function filterValue(f) {
    var n = pickedCount(f);
    if (n === f.people.length) return "Everyone";
    if (!n) return "No one";
    if (n === 1) return f.people.filter(function (p) { return f.picked[p.id]; })[0].name;
    return n + " of " + f.people.length;
  }

  function filterHtml(def) {
    var f = state.filters[def.key];
    return '<details class="rp-filter" data-filter="' + def.key + '">' +
      '<summary class="rp-filter-btn"><span class="rp-filter-label">' + def.label + '</span>' +
        '<span class="rp-filter-value">' + esc(filterValue(f)) + "</span></summary>" +
      '<div class="rp-filter-panel">' +
        '<div class="rp-filter-all"><button type="button" data-all="1">Select all</button>' +
          '<button type="button" data-all="0">Clear all</button></div>' +
        (f.people.length ? '<ul class="rp-filter-list">' + f.people.map(function (p) {
          return '<li><label><input type="checkbox" value="' + esc(p.id) + '"' + (f.picked[p.id] ? " checked" : "") + ">" +
            "<span>" + esc(p.name) + "</span><small>" + p.count + '<span class="cm-sr"> ' +
            def.unit[p.count === 1 ? 0 : 1] + "</span></small></label></li>";
        }).join("") + "</ul>" : '<p class="rp-filter-none">No ' + def.unit[1] + " in this round.</p>") +
      "</div></details>";
  }

  function renderFilters() {
    var box = document.getElementById("rpFilters");
    if (!box) return;
    box.innerHTML = FILTERS.map(filterHtml).join("") + '<p class="rp-filter-status" id="rpFilterStatus" role="status"></p>';
    box.addEventListener("change", onFilterChange);
    box.addEventListener("click", onFilterClick);
    // one list open at a time; toggle doesn't bubble, so listen as it goes down
    box.addEventListener("toggle", function (ev) {
      if (!ev.target.open) return;
      box.querySelectorAll("details.rp-filter[open]").forEach(function (d) { if (d !== ev.target) d.open = false; });
    }, true);
    document.addEventListener("click", function (ev) {
      if (!ev.target.closest(".rp-filter")) closeFilters(false);
    });
    document.addEventListener("keydown", function (ev) { if (ev.key === "Escape") closeFilters(true); });
  }

  function closeFilters(refocus) {
    document.querySelectorAll("#rpFilters details.rp-filter[open]").forEach(function (d) {
      d.open = false;
      if (refocus && d.contains(document.activeElement)) d.querySelector("summary").focus();
    });
  }

  function onFilterChange(ev) {
    var box = ev.target.closest("details.rp-filter");
    if (!box || ev.target.type !== "checkbox") return;
    var f = state.filters[box.getAttribute("data-filter")];
    if (ev.target.checked) f.picked[ev.target.value] = true;
    else delete f.picked[ev.target.value];
    applyFilters();
  }

  function onFilterClick(ev) {
    var all = ev.target.closest("button[data-all]");
    if (all) {
      var box = all.closest("details.rp-filter"), f = state.filters[box.getAttribute("data-filter")], on = all.getAttribute("data-all") === "1";
      f.picked = {};
      if (on) f.people.forEach(function (p) { f.picked[p.id] = true; });
      box.querySelectorAll('input[type="checkbox"]').forEach(function (cb) { cb.checked = on; });
      applyFilters();
      return;
    }
    if (ev.target.closest("button[data-reset]")) {
      FILTERS.forEach(function (def) {
        var f = state.filters[def.key];
        f.people.forEach(function (p) { f.picked[p.id] = true; });
      });
      document.querySelectorAll('#rpFilters input[type="checkbox"]').forEach(function (cb) { cb.checked = true; });
      applyFilters();
    }
  }

  // Hides what the filters leave out, with a class (never the hidden
  // attribute, which .rp-track's own display would beat), and says how
  // much is showing. Runs after every redraw of the tracks.
  function applyFilters() {
    var fs = state.filters;
    if (!fs || !state.host) return;
    var byOn = filterOn(fs.by), fromOn = filterOn(fs.from);
    var tracks = state.host.querySelectorAll(".rp-track"), shown = 0, comments = 0;
    tracks.forEach(function (t) {
      var keep = !byOn || !!fs.by.picked[t.getAttribute("data-submitter")];
      var theirs = 0;
      t.querySelectorAll(".rp-vote").forEach(function (v) {
        var ok = !fromOn || (v.classList.contains("has-comment") && !!fs.from.picked[v.getAttribute("data-voter")]);
        v.classList.toggle("is-filtered", !ok);
        if (ok && v.classList.contains("has-comment")) theirs++;
      });
      if (fromOn && !theirs) keep = false;
      t.classList.toggle("is-filtered", !keep);
      if (keep) { shown++; comments += theirs; }
    });
    document.querySelectorAll("#rpFilters details.rp-filter").forEach(function (d) {
      var f = fs[d.getAttribute("data-filter")];
      d.classList.toggle("is-on", filterOn(f));
      d.querySelector(".rp-filter-value").textContent = filterValue(f);
    });
    var status = document.getElementById("rpFilterStatus");
    if (!status) return;
    status.innerHTML = !byOn && !fromOn ? ""
      : (shown ? "Showing " + shown + " of " + counted(tracks.length, "track") + (fromOn ? ", " + counted(comments, "comment") : "")
               : "Nothing matches these filters") +
        '. <button type="button" class="rp-filter-reset" data-reset="1">Show everything</button>';
  }

  function renderRoundPage(d, roundId) {
    var page = document.getElementById("roundPage");
    var i = -1;
    for (var k = 0; k < d.rounds.length; k++) if (d.rounds[k].id === roundId) i = k;
    if (i === -1) {
      page.innerHTML = '<section class="shell rp-head"><a class="rp-back" href="' + esc(d.key) + '">&larr; ' + esc(d.label) + "</a>" +
        "<h1>Round not found</h1><p class=\"hero-line\">That round isn\u2019t in " + esc(d.label) + ". It may be from an older link.</p></section>";
      return;
    }
    var r = d.rounds[i], c = roundCounts(r), status = roundStatus(r), top = winners(r);
    state.roundId = r.id;
    state.names = {};
    (d.competitors || []).forEach(function (p) { state.names[p.id] = p.name; });
    document.title = "PFML - " + r.name;

    var recap = status ? [] : recapLines(r, state.names);
    var winLine = status ? "" : top.length > 1
      ? "Tied at the top: " + top.map(function (s) { return "<b>" + personLink(s.submitterId, s.submitterName) + "</b>"; }).join(" &amp; ")
      : top.length ? "<b>" + personLink(top[0].submitterId, top[0].submitterName) + "</b> won it with " + esc(top[0].title) : "";

    page.innerHTML =
      '<section class="shell rp-head">' +
        '<a class="rp-back" href="' + esc(d.key) + '#block-rounds">&larr; ' + esc(d.label) + "</a>" +
        roundJumpHtml(d, i) +
        '<p class="rp-kicker">Round ' + (i + 1) + " of " + d.rounds.length + (r.startedAt ? " &middot; " + esc(dateOf(r.startedAt)) : "") + "</p>" +
        "<h1>" + esc(r.name) + "</h1>" +
        (r.description ? '<p class="rp-prompt">' + esc(r.description) + "</p>" : "") +
        // who wrote the prompt, for a round set up on the site (app.js)
        '<p class="rp-prompter" id="rpPrompter" hidden></p>' +
        (winLine ? '<p class="rp-winner">' + winLine + "</p>" : "") +
        '<div class="rp-meta">' +
          (status ? '<span class="rp-chip">' + esc(status) + "</span>"
                  : '<span class="rp-chip">' + counted(c.tracks, "track") + '</span><span class="rp-chip">' + counted(c.votes, "vote") +
                    '</span><span class="rp-chip">' + counted(c.comments, "comment") + "</span>") +
          // https only, like the Home tiles: a swapped data file can't plant a javascript: link
          (/^https:\/\//i.test(r.playlistUrl || "") ? '<a class="pill" href="' + esc(r.playlistUrl) + '" target="_blank" rel="noopener">Round playlist &nearr;</a>' : "") +
        "</div>" + (status ? "" : recapHtml(recap)) + navHtml(d, i, "top") +
      "</section>" +
      // listening (listen.js), when the round was also run on the site
      '<section class="shell block rp-listen" id="rpListen" hidden></section>' +
      '<section class="shell rp-body">' + (status ? "" : '<div class="rp-filters" id="rpFilters"></div>') + '<div id="rpTracks"></div></section>' +
      // a round with Spectators: the podium points they earned (build.py)
      (r.spectators && r.spectators.length ? '<section class="shell block">' + PFML.podiumHtml(r.spectators) + "</section>" : "") +
      // the voters' lounge, read-only, when the round voted on the site (lounge.js)
      '<section class="shell block lg" id="rpLounge" hidden></section>' +
      '<section class="shell rp-foot">' + navHtml(d, i, "bottom") + "</section>";

    var jump = document.getElementById("rpJump");
    if (jump) jump.addEventListener("change", function () {
      if (jump.value && jump.value !== r.id) location.href = roundUrl(d.key, jump.value);
    });

    state.host = document.getElementById("rpTracks");
    if (status) { state.host.innerHTML = '<p class="rp-empty">Nothing to show yet: ' + esc(status.toLowerCase()) + ".</p>"; return; }

    // An inbox link (account.js) names one comment: &c=<comment id>, plus
    // &thread=1 for a reply, which opens that comment's replies.
    var params = new URLSearchParams(location.search);
    var target = params.get("c");
    if (target && params.get("thread") === "1") state.threads[target] = true;

    state.filters = filtersFor(r);
    renderFilters();

    // Tracks and votes render straight away; the member layer fills in when
    // it arrives, so a slow connection still shows the round immediately.
    renderTracks(r);
    showTarget(target);
    state.host.addEventListener("click", onClick);
    state.host.addEventListener("submit", onSubmit);
    state.host.addEventListener("input", onEmojiSearch);
    state.host.addEventListener("input", onReplyInput);
    state.host.addEventListener("keydown", onReplyKey);
    document.addEventListener("click", closePickerFromOutside);
    document.addEventListener("keydown", closePickerOnEscape);
    window.addEventListener("scroll", schedulePins, { passive: true });
    window.addEventListener("resize", schedulePins);
    if (window.visualViewport) {
      visualViewport.addEventListener("resize", fitSheetToViewport);
      visualViewport.addEventListener("scroll", fitSheetToViewport);
    }
    Promise.all([api().people(), loadSocial(r.id)]).then(function (res) {
      state.people = res[0];
      renderTracks(r);
      // again: the member layer made every comment above it taller
      showTarget(target);
    }).catch(function (err) {
      state.host.insertAdjacentHTML("afterbegin",
        '<p class="rp-empty">Couldn\u2019t load member votes and replies: ' + esc(err && err.message ? err.message : err) + "</p>");
    });
  }

  // Brings the linked comment into view and marks it briefly. Instant, not
  // smooth: the page's smooth scrolling would slide past a second call.
  function showTarget(id) {
    if (!id) return;
    var card = state.host.querySelector('.rp-vote[data-id="' + cssEscape(id) + '"]');
    if (!card) return;
    card.classList.add("is-target");
    card.scrollIntoView({ block: "center", behavior: "instant" });
  }

  function loadSocial(roundId) {
    return api().loadRound(roundId).then(function (res) {
      state.social = { votes: groupBy(res.votes), reactions: groupBy(res.reactions), replies: groupBy(res.replies) };
    });
  }

  /* ---- actions ---- */

  // Redraws one comment. A reply being typed survives it: the text is in
  // state.drafts (voteHtml writes it back), and if the box had focus, the
  // new box gets it back with the cursor where it was, so a vote or a
  // reaction on the same comment doesn't wipe or interrupt the reply.
  function rerenderVote(id) {
    var node = state.host.querySelector('.rp-vote[data-id="' + cssEscape(id) + '"]');
    var row = state.index[id];
    if (!node || !row) return;
    var typing = document.activeElement && document.activeElement.tagName === "TEXTAREA" &&
      node.contains(document.activeElement) ? document.activeElement : null;
    var wrap = document.createElement("div");
    wrap.innerHTML = voteHtml(row);
    var fresh = wrap.firstChild;
    node.replaceWith(fresh);
    applyFilters();
    var box = fresh.querySelector('form[data-act="reply"] textarea');
    if (box && box.value) fitReplyBox(box);
    if (box && typing) {
      box.focus();
      box.setSelectionRange(typing.selectionStart, typing.selectionEnd);
    }
    var picker = state.picker === id && fresh.querySelector(".cm-picker");
    if (picker) {
      if (state.pickerMore) fillEmojiGrid(picker, id);
      placePicker(picker);
    }
  }

  // Keeps the popover on screen: it opens from the "add a reaction"
  // button's left edge, which can sit near the right of a wrapped row.
  // The phone-width bottom sheet is position: fixed and needs no nudge,
  // just fitSheetToViewport().
  function placePicker(picker) {
    if (getComputedStyle(picker).position === "fixed") { fitSheetToViewport(); return; }
    var width = document.documentElement.clientWidth;
    var over = picker.getBoundingClientRect().right - (width - 8);
    if (width && over > 0) picker.style.left = -over + "px";
  }

  // iOS doesn't shrink the layout viewport for its keyboard, so a sheet
  // pinned to bottom: 12px sits behind the keyboard while a member types
  // a search. visualViewport says how much is actually visible; lift the
  // sheet above that, and shrink it to fit.
  function fitSheetToViewport() {
    var sheet = state.host && state.host.querySelector(".cm-picker.is-more");
    var vv = window.visualViewport;
    if (!sheet || !vv || getComputedStyle(sheet).position !== "fixed") return;
    var hidden = Math.max(0, window.innerHeight - (vv.height + vv.offsetTop));
    sheet.style.bottom = hidden + 12 + "px";
    sheet.style.maxHeight = Math.max(160, vv.height - 24) + "px";
  }

  // Takes a function, not a promise, so nothing is sent while an earlier
  // action is still saving, and a failure always tells the member.
  function refreshAfter(action, id) {
    if (state.busy) return;
    state.busy = true;
    Promise.resolve().then(action).then(function () { return loadSocial(state.roundId); })
      .then(function () { rerenderVote(id); })
      .catch(function (err) { alert("That didn\u2019t save: " + (err && err.message ? err.message : err)); })
      .then(function () { state.busy = false; });
  }

  function onClick(ev) {
    var btn = ev.target.closest("[data-act]");
    if (!btn || btn.tagName === "FORM") return;
    var card = btn.closest(".rp-vote[data-id]");
    if (!card || !state.social) return;
    var id = card.getAttribute("data-id");
    var act = btn.getAttribute("data-act");

    if (act === "vote") {
      var want = parseInt(btn.getAttribute("data-v"), 10);
      var mine = votesFor(id).mine;
      refreshAfter(function () { return api().setVote(id, mine === want ? 0 : want); }, id);
    } else if (act === "react") {
      var key = btn.getAttribute("data-r");
      var on = reactionsFor(id)[key];
      // Close whichever picker is open now, not after the save: a chip on
      // another comment would otherwise leave that one's picker stuck open,
      // and so would a failed or dropped save on this one.
      var open = state.picker;
      state.picker = null;
      state.pickerMore = false;
      if (open) rerenderVote(open);
      refreshAfter(function () { return api().toggleReaction(id, key, !(on && on.mine)); }, id);
    } else if (act === "picker") {
      if (state.picker === id) { closePicker(); return; }
      var was = state.picker;
      state.picker = id;
      state.pickerMore = false;
      if (was) rerenderVote(was);
      rerenderVote(id);
    } else if (act === "more") {
      state.pickerMore = true;
      rerenderVote(id);
      // Straight into the search box where there's a real keyboard; on a
      // touch screen that would throw up the on-screen keyboard over the
      // grid before the member has decided to search rather than browse.
      if (window.matchMedia && matchMedia("(hover: hover) and (pointer: fine)").matches) {
        var box = state.host.querySelector('.rp-vote[data-id="' + cssEscape(id) + '"] .cm-emoji-search');
        if (box) box.focus();
      }
    } else if (act === "emoji-group") {
      var picker = btn.closest(".cm-picker");
      state.emojiGroup = parseInt(btn.getAttribute("data-g"), 10) || 0;
      var input = picker.querySelector(".cm-emoji-search");
      if (input) input.value = "";
      fillEmojiGrid(picker, id);
    } else if (act === "thread") {
      state.threads[id] = !state.threads[id];
      rerenderVote(id);
      if (state.threads[id]) {
        var ta = state.host.querySelector('.rp-vote[data-id="' + cssEscape(id) + '"] textarea');
        if (ta) ta.focus();
      }
    } else if (act === "delete") {
      if (!confirm("Delete this reply?")) return;
      var replyId = parseInt(btn.getAttribute("data-reply"), 10);
      refreshAfter(function () { return api().deleteReply(replyId); }, id);
    }
  }

  // The reply box grows with what's typed (up to its CSS max-height, then
  // scrolls), and Send stays disabled until there's something to send.
  function onReplyInput(ev) {
    var ta = ev.target;
    if (ta.tagName !== "TEXTAREA" || !ta.closest('form[data-act="reply"]')) return;
    var card = ta.closest(".rp-vote[data-id]");
    if (card) {
      var id = card.getAttribute("data-id");
      if (ta.value) state.drafts[id] = ta.value;
      else delete state.drafts[id];
    }
    fitReplyBox(ta);
    var send = ta.closest("form").querySelector(".cm-send");
    if (send) send.disabled = !ta.value.trim();
  }

  function fitReplyBox(ta) {
    ta.style.height = "auto";
    ta.style.height = ta.scrollHeight + "px";
  }

  // Ctrl/Cmd+Enter sends; plain Enter is a new line, as in any chat box
  // that allows more than one line.
  function onReplyKey(ev) {
    if (ev.key !== "Enter" || !(ev.ctrlKey || ev.metaKey)) return;
    var form = ev.target.closest && ev.target.closest('form[data-act="reply"]');
    if (!form) return;
    ev.preventDefault();
    if (form.requestSubmit) form.requestSubmit();
    else form.dispatchEvent(new Event("submit", { cancelable: true, bubbles: true }));
  }

  function onSubmit(ev) {
    var form = ev.target.closest('form[data-act="reply"]');
    if (!form) return;
    ev.preventDefault();
    var id = form.closest(".rp-vote[data-id]").getAttribute("data-id");
    var text = form.querySelector("textarea").value.trim();
    if (!text) return;
    state.threads[id] = true;
    // The draft goes only once the reply is saved; if it fails, it stays.
    refreshAfter(function () { return api().addReply(id, text).then(function () { delete state.drafts[id]; }); }, id);
  }

  // `quiet` skips handing focus back to the + button: after a tap
  // elsewhere, focusing it could scroll the page away from that tap.
  function closePicker(quiet) {
    var id = state.picker;
    if (!id) return;
    state.picker = null;
    state.pickerMore = false;
    rerenderVote(id);
    if (quiet) return;
    var btn = state.host.querySelector('.rp-vote[data-id="' + cssEscape(id) + '"] .cm-add');
    if (btn) btn.focus();
  }

  // A tap anywhere but the picker (or the button that opened it) closes
  // it, like any popover. The button's own click is left to onClick,
  // which toggles it.
  function closePickerFromOutside(ev) {
    if (!state.picker || !ev.target.closest) return;
    if (ev.target.closest(".cm-picker, .cm-add")) return;
    closePicker(true);
  }

  function closePickerOnEscape(ev) {
    if (ev.key === "Escape" && state.picker) closePicker();
  }

  // Redraws the "More" panel's grid as a member types. This used to set
  // `hidden` on ~1,900 existing buttons, which did nothing on screen: the
  // buttons' own `display` rule beats the `hidden` attribute, so every
  // emoji stayed visible (measured: 1,907 "hidden", 1,908 displayed).
  // Drawing only the matches can't fail that way, and is far less work.
  function onEmojiSearch(ev) {
    if (!ev.target.classList.contains("cm-emoji-search")) return;
    var picker = ev.target.closest(".cm-picker");
    var card = picker && picker.closest(".rp-vote[data-id]");
    if (card) fillEmojiGrid(picker, card.getAttribute("data-id"));
  }

  // A round run on the site that isn't in the stats yet (one voted in Music
  // League, until its export comes in; one voted here, until its results are
  // published): its name, prompt and where it's up to, and the listening
  // section (listen.js), which app.js fills.
  function renderSiteRoundPage(r, label) {
    var page = document.getElementById("roundPage");
    var phase = PFML.roundPhase(r);
    document.title = "PFML - " + r.name;
    var where = r.paused && (phase === "submitting" || phase === "voting")
        ? PFML.pauseNote(r, phase === "submitting" ? r.closes_at : r.voting_closes_at)
      : phase === "upcoming" ? "Opens " + PFML.closes(r.opens_at).at
      : phase === "submitting" ? "Taking tracks until " + PFML.closes(r.closes_at).at
      : phase === "voting" ? "Voting until " + PFML.closes(r.voting_closes_at).at
      : phase === "finished" ? "Voting closed: the results come with the next update"
      : "Submissions closed: the results come once the round is in the stats";
    page.innerHTML =
      '<section class="shell rp-head">' +
        '<a class="rp-back" href="./">&larr; Home</a>' +
        '<p class="rp-kicker">' + esc(label) + "</p>" +
        "<h1>" + esc(r.name) + "</h1>" +
        (r.prompt ? '<p class="rp-prompt">' + esc(r.prompt) + "</p>" : "") +
        // a hidden prompt (README, Hidden prompts and guesses)
        (r.prompt_hidden ? '<p class="rp-prompt rp-hidden">The prompt is hidden from Spectators until voting closes.</p>' : "") +
        '<p class="rp-prompter" id="rpPrompter" hidden></p>' +
        '<div class="rp-meta"><span class="rp-chip">' + esc(where) + "</span></div>" +
      "</section>" +
      // a Spectator's guess at what's hidden, while voting is open (guess.js)
      '<section class="shell block gs" id="rpGuess" hidden></section>' +
      '<section class="shell block rp-listen" id="rpListen" hidden></section>' +
      // the results, once voting here has closed (voting.js)
      '<section class="shell block" id="rpVote" hidden></section>' +
      // the voters' lounge: live while voting, read-only under the results after (lounge.js)
      '<section class="shell block lg" id="rpLounge" hidden></section>';
  }

  window.PFMLRounds = { renderList: renderList, renderRoundPage: renderRoundPage, renderSiteRoundPage: renderSiteRoundPage };
})();
