/* PFML — members-only gate.

   Every page loads this before app.js. Nothing on the page shows, and no
   season data is fetched, until the visitor is signed in with Google AND
   that Google account is linked to a Music League player (a "member").
   The season JSON itself lives in a private Supabase bucket that only
   members can read, so this gate isn't just cosmetic: a visitor who gets
   around it still gets no data.

   Linking happens once, through an invite link (?invite=CODE) made by
   scripts/invites.py. The code is kept in localStorage across the Google
   round trip, then claimed with the claim_invite() database function.

   Exposes window.PFML:
     ready     Promise, resolves with the member once they're let in
     member    { competitorId, name, role } after ready
     loadJSON  (name) -> Promise of parsed JSON from the private bucket
     api       the comment votes / reactions / replies operations, and the
               inbox's queries
     signOut   ()
   The header's account menu and inbox live in account.js, which also adds
   the display helpers the page scripts share (avatar, reactionGlyph, when).
   Every members-only page loads auth.js, then account.js, then its page
   scripts, so those can rely on all of this being there. */

(function () {
  "use strict";

  // Addresses never show a .html ending: GitHub Pages serves /career from
  // career.html (measured, query strings included), so an old bookmark to
  // career.html still loads and the address bar is quietly tidied to
  // /career, keeping ?query and #hash. First thing on the page, so the
  // sign-in return path and invite handling below only ever see the clean
  // address. The same lines sit inline in features.html and privacy.html.
  if (/\.html$/i.test(location.pathname)) {
    history.replaceState(history.state, "",
      location.pathname.replace(/\.html$/i, "").replace(/\/index$/i, "/") + location.search + location.hash);
  }

  var cfg = window.PFML_CONFIG || {};
  var INVITE_KEY = "pfml.invite";
  var BUCKET = "league-data";

  var sessionUserId = null;   // set before any auth event fires; see start()
  var inviteInMemory = null;  // the invite, when localStorage won't hold it

  var resolveReady;
  var PFML = window.PFML = {
    ready: new Promise(function (r) { resolveReady = r; }),
    member: null,
    loadJSON: null,
    api: null,
    signOut: null
  };

  function esc(s) {
    return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  }

  /* ---- the gate card ---- */

  var gate = document.createElement("div");
  gate.id = "gate";
  document.body.appendChild(gate);

  function showGate(title, bodyHtml, actions) {
    document.body.classList.remove("auth-checking");
    document.body.classList.add("gated");
    gate.hidden = false;
    gate.innerHTML =
      '<div class="gate-card">' +
      '<div class="gate-mark">PFML</div>' +
      "<h1>" + esc(title) + "</h1>" + bodyHtml +
      '<div class="gate-actions"></div>' +
      // The only thing a signed-out visitor can see, so the privacy
      // policy is linked here as well as in the page footers.
      '<p class="gate-links"><a href="privacy">Privacy and Security</a> &middot; <a href="features">Site features</a></p></div>';
    var row = gate.querySelector(".gate-actions");
    (actions || []).forEach(function (a) {
      var b = document.createElement("button");
      b.type = "button";
      b.className = a.primary ? "gate-btn is-primary" : "gate-btn";
      b.textContent = a.label;
      b.addEventListener("click", a.onClick);
      row.appendChild(b);
    });
  }

  function openSite() {
    document.body.classList.remove("gated", "auth-checking");
    gate.hidden = true;
    gate.innerHTML = "";
  }

  // Members moving between pages used to see the "Signing you in" card on
  // every load, because the check (saved session, then a membership
  // lookup) runs before anything shows. When this browser already holds a
  // saved sign-in, show the page's own shell with a thin loading bar
  // instead; the page still has no data until the check lets them in, and
  // if it fails, the usual card replaces it. The key is supabase-js's
  // default, sb-<project ref>-auth-token (read from the pinned 2.116.0).
  function hasSavedSession() {
    try {
      var ref = new URL(cfg.supabaseUrl).hostname.split(".")[0];
      return !!localStorage.getItem("sb-" + ref + "-auth-token");
    } catch (e) {
      return false;
    }
  }

  function showChecking() {
    document.body.classList.remove("gated");
    document.body.classList.add("auth-checking");
    gate.hidden = true;
    gate.innerHTML = "";
  }

  /* ---- invite code, kept across the Google redirect ---- */

  function stashInviteFromUrl() {
    var params = new URLSearchParams(location.search);
    var code = params.get("invite");
    if (!code) return;
    try { localStorage.setItem(INVITE_KEY, code); } catch (e) { /* private mode: claimed below from memory */ }
    inviteInMemory = code;
    // Take it out of the address bar, so it isn't copied or bookmarked and
    // reused. It's one-time anyway, but no need to leave it lying around.
    params.delete("invite");
    var rest = params.toString();
    history.replaceState(null, "", location.pathname + (rest ? "?" + rest : "") + location.hash);
  }
  function pendingInvite() {
    try { return localStorage.getItem(INVITE_KEY) || inviteInMemory; }
    catch (e) { return inviteInMemory; }
  }
  function clearInvite() {
    inviteInMemory = null;
    try { localStorage.removeItem(INVITE_KEY); } catch (e) { /* nothing to clear */ }
  }

  stashInviteFromUrl();

  if (!cfg.supabaseUrl || !cfg.supabasePublishableKey) {
    showGate("Almost ready",
      "<p>The members-only login isn't configured yet. site/config.js needs the Supabase project URL and publishable key.</p>");
    return;
  }
  if (!window.supabase || !window.supabase.createClient) {
    showGate("Couldn't load sign-in",
      "<p>The sign-in library didn't load. Check your connection and reload.</p>",
      [{ label: "Reload", primary: true, onClick: function () { location.reload(); } }]);
    return;
  }

  var client = window.supabase.createClient(cfg.supabaseUrl, cfg.supabasePublishableKey, {
    auth: { flowType: "pkce", persistSession: true, autoRefreshToken: true, detectSessionInUrl: true }
  });

  /* ---- where to land after sign-in ----
     Google sends people back to the bare page (location.pathname), the
     address Supabase's redirect list is known to accept, so a round link's
     ?s=...&r=... would be lost on the way. Keep it for this tab instead and
     put it back once the session exists, before any page code runs. */

  var RETURN_KEY = "pfml.return";

  function stashReturn() {
    var rest = location.search + location.hash;
    if (!rest) return;
    try { sessionStorage.setItem(RETURN_KEY, JSON.stringify({ path: location.pathname, rest: rest })); } catch (e) { /* no storage: lands on the bare page */ }
  }
  function restoreReturn() {
    var saved = null;
    try { saved = JSON.parse(sessionStorage.getItem(RETURN_KEY) || "null"); sessionStorage.removeItem(RETURN_KEY); } catch (e) { return; }
    if (!saved || saved.path !== location.pathname || typeof saved.rest !== "string") return;
    if (location.search || location.hash) return;   // the address already says where to go
    history.replaceState(null, "", location.pathname + saved.rest);
  }

  // prompt=select_account: Google shows its account picker every time,
  // rather than quietly reusing the account the browser last signed in
  // with, so someone who picked the wrong one can pick again (asked for
  // 2026-10-24). Supabase passes it on to Google (measured that day: the
  // authorize redirect carries it to accounts.google.com).
  function signIn() {
    stashReturn();
    client.auth.signInWithOAuth({
      provider: "google",
      options: { redirectTo: location.origin + location.pathname, queryParams: { prompt: "select_account" } }
    }).then(function (res) {
      if (res.error) showGate("Sign-in didn't start", "<p>" + esc(res.error.message) + "</p>",
        [{ label: "Try again", primary: true, onClick: signIn }]);
    });
  }

  PFML.signOut = function () {
    client.auth.signOut().then(function () { location.reload(); });
  };

  // Signed in with the wrong Google account: leave this site's session and
  // go straight back to Google's account picker. A pending invite stays
  // (it's kept apart from the session), so it's claimed by the account
  // picked next.
  function useAnotherAccount() {
    client.auth.signOut().then(signIn, signIn);
  }

  function membership(userId) {
    return client.from("members")
      .select("competitor_id, role, players(name)")
      .eq("user_id", userId)
      .maybeSingle()
      .then(function (res) {
        if (res.error) throw res.error;
        if (!res.data) return null;
        return {
          competitorId: res.data.competitor_id,
          role: res.data.role,
          name: res.data.players ? res.data.players.name : "Member"
        };
      });
  }

  function showSignIn() {
    var invited = !!pendingInvite();
    showGate(invited ? "You're invited" : "Members only",
      invited
        ? "<p>Sign in with Google to link your account to your Music League player. You only do this once.</p>"
        : "<p>This is the private site for our Music League. Sign in with the Google account you linked when you joined.</p>" +
          '<p class="gate-fine">New here? You need a personal invite link from the league organizer.</p>',
      [{ label: "Sign in with Google", primary: true, onClick: signIn }]);
  }

  function showNotLinked(user) {
    showGate("Not linked to a player yet",
      "<p>You're signed in as <b>" + esc(user.email || "a Google account") + "</b>, but that account isn't linked to anyone in the league.</p>" +
      "<p>Open the personal invite link the league organizer sent you, and sign in with this same Google account. " +
      "If you meant to use a different Google account, pick it here.</p>",
      [{ label: "Use a different Google account", primary: true, onClick: useAnotherAccount },
       { label: "Sign out", onClick: PFML.signOut }]);
  }

  // The header's account menu and inbox are account.js, which waits on
  // PFML.ready like the page code does.
  function letIn(member) {
    PFML.member = member;
    openSite();
    resolveReady(member);
  }

  function start() {
    // An invite still gets the card: linking an account is a real step.
    if (hasSavedSession() && !pendingInvite()) showChecking();
    else showGate("Signing you in", "<p>One moment.</p>");
    client.auth.getSession().then(function (res) {
      var session = res.data && res.data.session;
      if (!session) { showSignIn(); return; }
      var user = session.user;
      sessionUserId = user.id;
      restoreReturn();
      return membership(user.id).then(function (member) {
        var code = pendingInvite();
        if (member) { if (code) clearInvite(); letIn(member); return; }
        if (!code) { showNotLinked(user); return; }
        showGate("Linking your account", "<p>One moment.</p>");
        return client.rpc("claim_invite", { invite_code: code }).then(function (claim) {
          clearInvite();
          if (claim.error) {
            showGate("That invite didn't work",
              "<p>" + esc(claim.error.message) + "</p>" +
              "<p>Ask the league organizer for a fresh link.</p>",
              [{ label: "Use a different Google account", primary: true, onClick: useAnotherAccount },
               { label: "Sign out", onClick: PFML.signOut }]);
            return;
          }
          return membership(user.id).then(function (m) { if (m) letIn(m); else showNotLinked(user); });
        });
      });
    }).catch(function (err) {
      showGate("Something went wrong signing in", "<p>" + esc(err && err.message ? err.message : err) + "</p>",
        [{ label: "Reload", primary: true, onClick: function () { location.reload(); } },
         { label: "Sign out", onClick: PFML.signOut }]);
    });
  }

  /* ---- data: the season JSON, from the private bucket ---- */

  var jsonCache = {};
  PFML.loadJSON = function (name) {
    if (!jsonCache[name]) {
      jsonCache[name] = client.storage.from(BUCKET).download(name).then(function (res) {
        if (res.error) throw new Error(name + ": " + res.error.message);
        return res.data.text();
      }).then(function (text) { return JSON.parse(text); })
        .catch(function (err) { delete jsonCache[name]; throw err; });   // a later call can retry
    }
    return jsonCache[name];
  };

  /* ---- comments: votes, reactions, replies ----
     Everything is keyed by the comment id build.py writes into the season
     JSON: "<round id>|<spotify uri>|<voter id>". A round's worth is loaded
     with one prefix match per table. */

  function must(res) { if (res.error) throw new Error(res.error.message); return res.data; }

  var peopleCache = null;   // asked for by both the page and the inbox; once per load is plenty

  PFML.api = {
    people: function () {
      if (peopleCache) return peopleCache;
      return peopleCache = Promise.all([
        client.from("members").select("user_id, competitor_id").then(must),
        client.from("players").select("competitor_id, name").then(must)
      ]).then(function (r) {
        var names = {};
        r[1].forEach(function (p) { names[p.competitor_id] = p.name; });
        var byUser = {};
        r[0].forEach(function (m) { byUser[m.user_id] = { competitorId: m.competitor_id, name: names[m.competitor_id] || "Member" }; });
        return byUser;
      }).catch(function (err) { peopleCache = null; throw err; });
    },
    loadRound: function (roundId) {
      var prefix = roundId + "|%";
      return Promise.all([
        client.from("comment_votes").select("comment_id, user_id, value").like("comment_id", prefix).then(must),
        client.from("comment_reactions").select("comment_id, user_id, reaction").like("comment_id", prefix).then(must),
        client.from("comment_replies").select("id, comment_id, user_id, body, created_at")
          .like("comment_id", prefix).order("created_at", { ascending: true }).then(must)
      ]).then(function (r) { return { votes: r[0], reactions: r[1], replies: r[2] }; });
    },
    setVote: function (commentId, value) {
      var uid = currentUserId();
      if (!value) {
        return client.from("comment_votes").delete().eq("comment_id", commentId).eq("user_id", uid).then(must);
      }
      return client.from("comment_votes").upsert({ comment_id: commentId, user_id: uid, value: value }).then(must);
    },
    toggleReaction: function (commentId, reaction, on) {
      var uid = currentUserId();
      if (on) return client.from("comment_reactions").insert({ comment_id: commentId, user_id: uid, reaction: reaction }).then(must);
      return client.from("comment_reactions").delete()
        .eq("comment_id", commentId).eq("user_id", uid).eq("reaction", reaction).then(must);
    },
    addReply: function (commentId, body) {
      return client.from("comment_replies").insert({ comment_id: commentId, user_id: currentUserId(), body: body }).then(must);
    },
    deleteReply: function (id) {
      return client.from("comment_replies").delete().eq("id", id).then(must);
    },
    // Reactions and replies other members left on this player's own vote
    // comments, newest first. A comment id ends "|<voter id>", so a suffix
    // match finds every comment they wrote, across every round and season.
    // `limit` of each: the inbox shows that many in all, so it never needs more.
    inbox: function (competitorId, limit) {
      var suffix = "%|" + competitorId, uid = currentUserId();
      return Promise.all([
        client.from("comment_reactions").select("comment_id, user_id, reaction, created_at")
          .like("comment_id", suffix).neq("user_id", uid).order("created_at", { ascending: false }).limit(limit).then(must),
        client.from("comment_replies").select("id, comment_id, user_id, body, created_at")
          .like("comment_id", suffix).neq("user_id", uid).order("created_at", { ascending: false }).limit(limit).then(must)
      ]).then(function (r) { return { reactions: r[0], replies: r[1] }; });
    },
    // When this member last opened their inbox (null before the first
    // time). Asked for on its own, not as part of the sign-in lookup, so a
    // database without the column yet breaks only the "new" count, never
    // signing in.
    inboxSeenAt: function () {
      return client.from("members").select("inbox_seen_at").eq("user_id", currentUserId()).maybeSingle()
        .then(must).then(function (row) { return row ? row.inbox_seen_at : null; });
    },
    markInboxSeen: function () {
      return client.rpc("mark_inbox_seen").then(must);
    },
    // Every reaction on this player's comments, for the profile page's
    // tally (which leaves out any they left on their own).
    reactionsOn: function (competitorId) {
      return client.from("comment_reactions").select("comment_id, user_id, reaction")
        .like("comment_id", "%|" + competitorId).then(must);
    },
    // ---- submitting on the site (README, Submissions on the site) ----
    // Rounds opened on the site, newest first.
    siteRounds: function () {
      // newest opening first, the latest 100; a season set up on the site
      // lays its rounds out ahead, so there can be many not opened yet.
      // Through the database's own list, which leaves out a hidden prompt
      // and its writer for a Spectator (README, Hidden prompts and guesses).
      return client.rpc("site_rounds_list").then(must).then(function (rows) { return rows || []; });
    },
    // A Spectator's guess at a hidden prompt and who wrote it (a DJ's
    // competitor id, or null), while voting is open and until their ballot
    // goes in; their own guess; and everyone's, with scores, once voting
    // has closed.
    savePromptGuess: function (roundId, guess, prompter) {
      return client.rpc("save_prompt_guess", { p_round: roundId, p_guess: guess, p_prompter: prompter || null }).then(must);
    },
    myPromptGuess: function (roundId) {
      return client.rpc("my_prompt_guess", { p_round: roundId }).then(must)
        .then(function (rows) { return (rows && rows[0]) || null; });
    },
    roundGuesses: function (roundId) {
      return client.rpc("site_round_guesses", { p_round: roundId }).then(must).then(function (rows) { return rows || []; });
    },
    setPromptGuessScore: function (guessId, score) {
      return client.rpc("set_prompt_guess_score", { p_guess: guessId, p_score: score }).then(must);
    },
    // Asks the grade-guesses Edge Function to score a finished round's
    // guesses that have none yet. Resolves to {graded: n} or {error}.
    gradeGuesses: function (roundId) {
      return client.functions.invoke("grade-guesses", { body: { round: roundId } }).then(function (res) {
        if (res.error) throw res.error;
        return res.data;
      });
    },
    // Everyone playing a round and their role in it, DJ or Spectator
    // ([{competitor_id, role, joined}]); [] for a round outside a season set
    // up on the site, where everyone is a DJ (README, DJs and Spectators).
    roundRoster: function (roundId) {
      return client.rpc("site_round_roster", { p_round: roundId }).then(must)
        .then(function (rows) { return rows || []; });
    },
    // The caller's own tracks for a round ([] for none; a round can take
    // more than one from each player). Nothing else on the site can tell
    // whose track is whose.
    mySubmissions: function (roundId) {
      return client.rpc("my_submission", { p_round: roundId }).then(must)
        .then(function (rows) { return rows || []; });
    },
    // Resolves to the submission's tag (the same one again on a change).
    submitTrack: function (roundId, platform, track) {
      return client.rpc("submit_track", { p_round: roundId, p_platform: platform, p_track: track }).then(must);
    },
    withdrawSubmission: function (roundId) {
      return client.rpc("withdraw_submission", { p_round: roundId }).then(must);
    },
    // A track with its description, in a round that blocks repeats: the
    // database checks it against the round as it goes in.
    submitDescribed: function (roundId, platform, track, fp) {
      return client.rpc("submit_described", { p_round: roundId, p_platform: platform, p_track: track,
        p_song: fp.song, p_names: fp.names, p_text: fp.text }).then(must);
    },
    // The note on one of the caller's tracks, by its tag, and whether voters
    // see it while they vote (off: only once the results are posted).
    setSubmissionNote: function (roundId, tag, note, inVoting) {
      return client.rpc("set_submission_note", { p_round: roundId, p_tag: tag, p_note: note, p_in_voting: !!inVoting }).then(must);
    },
    // The commissioners' announcements, newest first. A member sees one once
    // its time has come (send_at), and one for a season only if they play
    // in it; commissioners see them all.
    announcements: function () {
      return client.from("site_announcements").select("id, body, created_by, created_at, send_at, season_key, edited_at, pushed_at")
        .order("created_at", { ascending: false }).limit(20).then(must);
    },
    // Now, or at sendAt; to everyone, or (seasonKey) to a season's players.
    postAnnouncement: function (body, sendAt, seasonKey) {
      return client.rpc("post_announcement", { p_body: body, p_send_at: sendAt || null, p_season: seasonKey || null }).then(must);
    },
    deleteAnnouncement: function (id) {
      return client.rpc("delete_announcement", { p_id: id }).then(must);
    },
    // One of the caller's tracks, by its tag (a round with more than one).
    withdrawTrack: function (roundId, tag) {
      return client.rpc("withdraw_track", { p_round: roundId, p_tag: tag }).then(must);
    },
    submissionCount: function (roundId) {
      return client.rpc("site_submission_count", { p_round: roundId }).then(must);
    },
    // A pick's fingerprint (folded song, artist names, free text; see
    // submit.js), saved for the caller's own track so later picks can be
    // checked against it, and the check itself: which kinds of repeat a
    // pick would be in the round, never which track or whose.
    describeSubmission: function (roundId, platform, track, fp) {
      return client.rpc("describe_submission", { p_round: roundId, p_platform: platform, p_track: track,
        p_song: fp.song, p_names: fp.names, p_text: fp.text }).then(must);
    },
    // The admin's league panel: players with an unused invite link and when
    // it was made (never the link), and when the data was last published
    // (the time index.json was uploaded to the members-only bucket).
    adminInviteStatus: function () {
      return client.rpc("admin_invite_status").then(must);
    },
    dataPublishedAt: function () {
      return client.storage.from("league-data").list("", { limit: 100 }).then(must).then(function (files) {
        var index = (files || []).filter(function (f) { return f.name === "index.json"; })[0];
        return index ? index.updated_at || index.created_at || null : null;
      });
    },
    // The player ids of everyone with a track in the round, in id order:
    // who, never which track (the user's call, 2026-10-23).
    roundSubmitters: function (roundId) {
      return client.rpc("site_round_submitters", { p_round: roundId }).then(must);
    },
    mySubmissionDescribed: function (roundId) {
      return client.rpc("my_submission_described", { p_round: roundId }).then(must);
    },
    roundRepeats: function (roundId, platform, track, fp) {
      return client.rpc("round_repeats", { p_round: roundId, p_platform: platform, p_track: track,
        p_song: fp.song, p_names: fp.names, p_text: fp.text }).then(must);
    },
    // Readable only once the round has closed (row level security). Each
    // gets its note when the database lets the reader see it: during voting
    // only the ones their submitters chose to show, every one once voting
    // has closed (site_submission_notes; README, Commissioner extras, Notes).
    roundSubmissions: function (roundId) {
      return Promise.all([
        client.from("site_submissions").select("id, tag, platform, track, position, title, artist, spotify_match, youtube_match, seconds, album, year").eq("round_id", roundId).then(must),
        client.from("site_submission_notes").select("submission_id, note").eq("round_id", roundId).then(must)
      ]).then(function (res) {
        var notes = {};
        (res[1] || []).forEach(function (n) { notes[n.submission_id] = n.note; });
        return (res[0] || []).map(function (s) { s.note = notes[s.id] || ""; return s; });
      });
    },
    // Voting on the site (README, Voting on the site). The caller's ballot:
    // [{submission, points, comment}], replacing any earlier one, while
    // voting is open; the database checks every rule again.
    castBallot: function (roundId, ballot) {
      return client.rpc("cast_ballot", { p_round: roundId, p_ballot: ballot }).then(must);
    },
    myBallot: function (roundId) {
      return client.rpc("my_ballot", { p_round: roundId }).then(must);
    },
    // The caller's ballot as it stands, saved as they give points and
    // comments, before it's whole; it never counts until castBallot. The
    // same draft on every device they sign in on. Resolves to when it was
    // saved. myBallotDraft: {ballot, saved_at}, or null for none.
    saveBallotDraft: function (roundId, ballot) {
      return client.rpc("save_ballot_draft", { p_round: roundId, p_ballot: ballot }).then(must);
    },
    myBallotDraft: function (roundId) {
      return client.rpc("my_ballot_draft", { p_round: roundId }).then(must)
        .then(function (rows) { return (rows && rows[0]) || null; });
    },
    // The round demo's practice ballot (round-demo.js), apart from every
    // real vote: its draft, or the ballot itself when submit, for the round
    // the demo copies. myDemoBallot: {draft, draft_saved_at, ballot}, or null.
    saveDemoBallot: function (roundId, ballot, submit) {
      return client.rpc("save_demo_ballot", { p_round: roundId, p_ballot: ballot, p_submit: !!submit }).then(must);
    },
    // The voters' lounge (lounge.js): where the caller stands, the
    // messages (aliases only, never who), sending one, reacting, and the
    // admin taking one down. practice: the round demo's practice lounge.
    loungeStatus: function (roundId, practice) {
      return client.rpc("lounge_status", { p_round: roundId, p_practice: !!practice }).then(must);
    },
    loungeMessages: function (roundId, practice) {
      return client.rpc("lounge_messages", { p_round: roundId, p_practice: !!practice }).then(must);
    },
    loungePost: function (roundId, practice, body) {
      return client.rpc("lounge_post", { p_round: roundId, p_practice: !!practice, p_body: body }).then(must);
    },
    loungeReact: function (messageId, reaction, on) {
      return client.rpc("lounge_react", { p_message: messageId, p_reaction: reaction, p_on: !!on }).then(must);
    },
    loungeRemove: function (messageId) {
      return client.rpc("lounge_remove", { p_message: messageId }).then(must);
    },
    myDemoBallot: function (roundId) {
      return client.rpc("my_demo_ballot", { p_round: roundId }).then(must)
        .then(function (rows) { return (rows && rows[0]) || null; });
    },
    // Player ids of everyone who has voted: who, never how.
    roundVoters: function (roundId) {
      return client.rpc("site_round_voters", { p_round: roundId }).then(must);
    },
    // Only once voting has closed: each track's submitter and score, and
    // every vote and comment with who gave it. Empty before.
    roundResults: function (roundId) {
      return client.rpc("site_round_results", { p_round: roundId }).then(must);
    },
    roundVotes: function (roundId) {
      return client.rpc("site_round_votes", { p_round: roundId }).then(must);
    },
    // ---- Secret Santa (README, Secret Santa) ----
    // Draws this member has something in: their own assignment, or a draw
    // revealed lately. Never who; the santa Edge Function unseals that.
    santaStatus: function () {
      return client.rpc("santa_status").then(must).then(function (rows) { return rows || []; });
    },
    // The santa Edge Function: "mine", "reveal", and for the admin "draw"
    // and "takeout". A refusal comes back as an Error with its words.
    santa: function (action, fields) {
      var body = Object.assign({ action: action }, fields || {});
      return client.functions.invoke("santa", { body: body }).then(function (res) {
        if (!res.error) return res.data;
        var ctx = res.error.context;
        return (ctx && typeof ctx.json === "function" ? ctx.json().catch(function () { return null; }) : Promise.resolve(null))
          .then(function (data) { throw new Error((data && data.error) || res.error.message || "Secret Santa didn’t answer."); });
      });
    },
    // The admin's draws: how many in each, never who.
    santaDraws: function () {
      return client.rpc("santa_draws_list").then(must).then(function (rows) { return rows || []; });
    },
    santaReveal: function (drawId) { return client.rpc("santa_reveal", { p_draw: drawId }).then(must); },
    santaWipe: function (drawId) { return client.rpc("santa_wipe", { p_draw: drawId }).then(must); },
    // Notes from the site itself in this member's inbox, newest first.
    myMessages: function () {
      return client.rpc("my_messages").then(must).then(function (rows) { return rows || []; });
    },
    // Track search on the Submit page, through the search-tracks Edge
    // Function (supabase/functions/), which holds the services' keys.
    // Resolves to {results: [...]} or {error: "quota" | ...}.
    searchTracks: function (service, q) {
      return client.functions.invoke("search-tracks", { body: { service: service, q: q } }).then(function (res) {
        if (res.error) throw res.error;
        return res.data;
      });
    },
    // Notifications on this device (README, Reminders): where the push
    // service can reach it, kept with the member's account; and a test,
    // sent by the send-reminders Edge Function to the caller's own devices.
    savePushSubscription: function (endpoint, p256dh, auth) {
      return client.rpc("save_push_subscription", { p_endpoint: endpoint, p_p256dh: p256dh, p_auth: auth }).then(must);
    },
    removePushSubscription: function (endpoint) {
      return client.rpc("remove_push_subscription", { p_endpoint: endpoint }).then(must);
    },
    // Which kinds of notification this member wants: one row, all true
    // unless they turned some off; and one switch at a time.
    myNotificationChoices: function () {
      return client.rpc("my_notification_choices").then(must);
    },
    setNotificationChoice: function (kind, on) {
      return client.rpc("set_notification_choice", { p_kind: kind, p_on: on }).then(must);
    },
    testPush: function () {
      return client.functions.invoke("send-reminders", { body: { test: true } }).then(function (res) {
        if (res.error) throw res.error;
        return res.data;
      });
    },
    // Admin only (row level security): open a round, or change one.
    openSiteRound: function (fields) {
      return client.from("site_rounds").insert(fields).select("id").then(must);
    },
    updateSiteRound: function (roundId, fields) {
      return client.from("site_rounds").update(fields).eq("id", roundId).select("id").then(must);
    },
    // The admin only: the rounds that were never really played, which can
    // be deleted ([{ round_id, tracks }]), and deleting one (README,
    // Deleting a round).
    deletableSiteRounds: function () {
      return client.rpc("deletable_site_rounds").then(must);
    },
    deleteSiteRound: function (roundId) {
      return client.rpc("delete_site_round", { p_round: roundId }).then(must);
    },
    // Seasons set up on the site (README, Seasons on the site), with who's
    // playing each.
    siteSeasons: function () {
      return client.from("site_seasons").select("key, name, description, point_budget, max_per_track, nonvoters_keep_points, " +
          "timing, submit_days, vote_days, songs_per_round, downvotes, max_down_per_track, services, repeat_rule, created_at, prompt_rotation, " +
          "site_season_players(competitor_id, role)")
        .order("key").then(must);
    },
    // Who's playing a season set up on the site, by name, with their role
    // for the season; [] for any other.
    seasonRoster: function (seasonKey) {
      return client.from("site_season_players").select("competitor_id, role, players(name)").eq("season_key", seasonKey).then(must)
        .then(function (rows) {
          return (rows || []).map(function (r) { return { id: r.competitor_id, name: r.players ? r.players.name : "Player", role: r.role }; })
            .sort(function (a, b) { return a.name.localeCompare(b.name); });
        });
    },
    // Someone who never played in Music League, by name (the admin or a
    // commissioner; README, Someone new). Resolves to their new player id.
    addPlayer: function (name) {
      return client.rpc("add_player", { p_name: name }).then(must);
    },
    // Every player the league has had, joined the site or not.
    allPlayers: function () {
      return client.from("players").select("competitor_id, name").then(must);
    },
    createSiteSeason: function (season) {
      return client.rpc("create_site_season", { p: season }).then(must);
    },
    updateSiteSeason: function (key, fields) {
      return client.rpc("update_site_season", { p_key: key, p: fields }).then(must);
    },
    // rules: the round's own rules and days, whatever isn't the season's
    // (README, Each round's own rules)
    addSiteSeasonRound: function (key, name, prompt, rules) {
      return client.rpc("add_site_season_round", { p_key: key, p_name: name, p_prompt: prompt, p_rules: rules || {} }).then(must);
    },
    moveSiteSeasonRound: function (roundId, earlier) {
      return client.rpc("move_site_season_round", { p_round: roundId, p_earlier: earlier }).then(must);
    },
    removeSiteSeasonRound: function (roundId) {
      return client.rpc("remove_site_season_round", { p_round: roundId }).then(must);
    },
    // Who's playing a season and as what: [{id, role}], role "dj" or
    // "spectator".
    setSiteSeasonRoster: function (key, players) {
      return client.rpc("set_site_season_roster", { p_key: key, p_players: players }).then(must);
    },
    // A round's own roles ({competitor id: role}, every player) and who
    // wrote its prompt ([competitor id]); null leaves either as it is.
    setSiteRoundPeople: function (roundId, roles, prompters) {
      return client.rpc("set_site_round_people", { p_round: roundId, p_roles: roles, p_prompters: prompters }).then(must);
    },
    // Each member's role, for the admin's Commissioners list.
    memberRoles: function () {
      return client.from("members").select("competitor_id, role").then(must);
    },
    // The admin makes a member a commissioner, or a member again.
    setCommissioner: function (competitorId, on) {
      return client.rpc("set_commissioner", { p_competitor: competitorId, p_on: on }).then(must);
    },
    // ---- commissioner tools (README, Commissioner tools) ----
    // Every season's open pause, started or not ([{season_key, season_name,
    // state: "paused" | "scheduled", starts_at, after_round_label,
    // resume_at, started_at, note}]): for members, the strip under the top
    // bar; for commissioners, the Now panel.
    pauses: function () {
      return client.rpc("site_pauses").then(must).then(function (rows) { return rows || []; });
    },
    // Pauses a season now (both null), at startsAt, or once afterRound's
    // voting closes; until resumeAt, or (null) until resumed.
    pauseSeason: function (key, startsAt, afterRound, resumeAt, note) {
      return client.rpc("pause_season", { p_key: key, p_starts_at: startsAt || null, p_after_round: afterRound || null,
        p_resume_at: resumeAt || null, p_note: note || "" }).then(must);
    },
    setPauseResume: function (key, resumeAt) {
      return client.rpc("set_pause_resume", { p_key: key, p_resume_at: resumeAt || null }).then(must);
    },
    // Resumes a paused season now, or cancels a pause that hasn't started.
    resumeSeason: function (key) {
      return client.rpc("resume_season", { p_key: key }).then(must);
    },
    // More time for the open round: hours, or days on the league's clock.
    // Resolves to the new deadline.
    extendSiteRound: function (roundId, hours, days) {
      return client.rpc("extend_site_round", { p_round: roundId, p_hours: hours || null, p_days: days || null }).then(must);
    },
    // Everyone playing a round and where they stand (never which track):
    // [{competitor_id, name, role, joined, tracks, voted, sitting}].
    roundStatus: function (roundId) {
      return client.rpc("site_round_status", { p_round: roundId }).then(must).then(function (rows) { return rows || []; });
    },
    // Pushes "still waiting on you" to everyone the round waits on, once
    // every 6 hours at most. Resolves to how many it went to.
    nudgeRound: function (roundId) {
      return client.rpc("nudge_round", { p_round: roundId }).then(must);
    },
    lastNudge: function (roundId) {
      return client.rpc("site_round_last_nudge", { p_round: roundId }).then(must);
    },
    // The caller asks to sit a round out (on), or takes it back.
    askSitOut: function (roundId, on) {
      return client.rpc("ask_sit_out", { p_round: roundId, p_on: !!on }).then(must);
    },
    // A commissioner says yes (or sets it) or no.
    decideSitOut: function (roundId, competitorId, approve) {
      return client.rpc("decide_sit_out", { p_round: roundId, p_competitor: competitorId, p_approve: !!approve }).then(must);
    },
    // The commissioners' activity log, newest first, a page at a time.
    activityLog: function (before, limit) {
      return client.rpc("site_activity_list", { p_before: before || null, p_limit: limit || 50 }).then(must)
        .then(function (rows) { return rows || []; });
    },
    // Prompt rotation: the caller's turns to write a prompt, sending one,
    // and the commissioners' list and their answer (name null drops it).
    myPromptTurns: function () {
      return client.rpc("my_prompt_turns").then(must).then(function (rows) { return rows || []; });
    },
    sendPromptTurn: function (roundId, name, prompt) {
      return client.rpc("send_prompt_turn", { p_round: roundId, p_name: name, p_prompt: prompt }).then(must);
    },
    promptTurns: function () {
      return client.rpc("site_prompt_turns_list").then(must).then(function (rows) { return rows || []; });
    },
    decidePromptTurn: function (roundId, name, prompt) {
      return client.rpc("decide_prompt_turn", { p_round: roundId, p_name: name, p_prompt: prompt }).then(must);
    },
    setSeasonRotation: function (key, on) {
      return client.rpc("set_site_season_rotation", { p_key: key, p_on: !!on }).then(must);
    },
    // A round's own days to submit and to vote (null: the season's), while
    // it hasn't opened.
    setSiteRoundDays: function (roundId, submitDays, voteDays) {
      return client.rpc("set_site_round_days", { p_round: roundId, p_submit: submitDays || null, p_vote: voteDays || null }).then(must);
    },
    // The admin only: a player's invite code (their unused one, or a new
    // one). The link is https://pfml.fun/?invite=<code>.
    createInvite: function (competitorId) {
      return client.rpc("create_invite", { p_competitor: competitorId }).then(must);
    },
    editAnnouncement: function (id, body, sendAt) {
      return client.rpc("edit_announcement", { p_id: id, p_body: body, p_send_at: sendAt || null }).then(must);
    },
    // ---- the live room (README, The live room) ----
    // "I'm here", and everything the room shows: the database's time, what's
    // playing, the decks, the crowd, and the chat (the last 200 messages, or
    // only those after `afterId`). Called every few seconds while the page
    // is open; it also moves the room along when a track's time is up.
    roomHere: function (afterId) {
      return client.rpc("room_here", { p_after: afterId || null }).then(must);
    },
    // What Home shows of the room while someone's DJing (README, Live now on
    // Home): what's playing, the decks and the crowd, or null. Looking
    // doesn't put the reader in the room.
    roomPeek: function () {
      return client.rpc("room_peek").then(must);
    },
    roomLeave: function () {
      return client.rpc("room_leave").then(must);
    },
    // Calls `onChange` whenever the room changes (Realtime, on the one row
    // members can read), and `onStatus(true|false)` as the connection comes
    // and goes: without it the page asks more often instead.
    roomWatch: function (onChange, onStatus) {
      var channel = client.channel("room")
        .on("postgres_changes", { event: "UPDATE", schema: "public", table: "room_state" }, function () { onChange(); })
        .subscribe(function (status) { onStatus(status === "SUBSCRIBED"); });
      return function () { client.removeChannel(channel); };
    },
    roomStepUp: function () { return client.rpc("room_step_up").then(must); },
    roomStepDown: function () { return client.rpc("room_step_down").then(must); },
    // Only the DJ playing, the admin or a commissioner (the database checks).
    roomSkip: function () { return client.rpc("room_skip").then(must); },
    roomRemoveDj: function (competitorId) {
      return client.rpc("room_remove_dj", { p_competitor: competitorId }).then(must);
    },
    // 1 Awesome, -1 Lame, 0 takes it back.
    roomVote: function (vote) { return client.rpc("room_vote", { p_vote: vote }).then(must); },
    roomSetLength: function (playId, seconds) {
      return client.rpc("room_set_length", { p_play: playId, p_seconds: seconds }).then(must);
    },
    roomSay: function (body) { return client.rpc("room_say", { p_body: body }).then(must); },
    roomRemoveMessage: function (id) { return client.rpc("room_remove_message", { p_id: id }).then(must); },
    roomRecent: function () {
      return client.rpc("room_recent").then(must).then(function (rows) { return rows || []; });
    },
    // The caller's own tracks: the queue first, in order (queue_pos), then
    // the rest of the library.
    roomLibrary: function () {
      return client.rpc("room_library").then(must).then(function (rows) { return rows || []; });
    },
    roomLibraryAdd: function (t, queue) {
      return client.rpc("room_library_add", { p_platform: t.platform, p_track: t.track, p_title: t.title,
        p_artist: t.artist || "", p_seconds: t.seconds || null, p_queue: !!queue }).then(must);
    },
    roomLibraryRemove: function (id) { return client.rpc("room_library_remove", { p_id: id }).then(must); },
    // The queue as a whole, top first; every other track goes back to the library.
    roomQueueSet: function (ids) { return client.rpc("room_queue_set", { p_ids: ids }).then(must); },
    me: function () { return currentUserId(); }
  };

  function currentUserId() { return sessionUserId; }
  client.auth.onAuthStateChange(function (_event, session) {
    sessionUserId = session && session.user ? session.user.id : null;
  });

  start();
})();
