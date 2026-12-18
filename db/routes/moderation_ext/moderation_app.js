// Alpine component for the review page. The Alpine CSP build cannot evaluate
// optional chaining or template literals in attributes, so the page registers
// this component by name and keeps all logic here. Everything that comes from
// other people is handed to the page as text and shown with x-text.
// This file is a defer script placed before the Alpine script, so the listener
// exists before Alpine starts.
document.addEventListener('alpine:init', function () {
  var TOKEN_KEY = '__pb_superusers__/_';
  var PAGE_SIZE = 50;
  var KIND_WORDS = { trail: 'trail', list: 'list', summit_log: 'summit log', comment: 'comment', actor: 'profile' };
  var TYPE_LABELS = { trail: 'Trail', list: 'List', summit_log: 'Summit log', comment: 'Comment', actor: 'Profile' };
  var CATEGORY_LABELS = {
    spam: 'spam',
    illegal: 'illegal content',
    harassment: 'harassment',
    sexual: 'sexual content',
    other: 'other'
  };
  var OUTCOME_LABELS = {
    dismissed: 'Resolved without action',
    deleted: 'Content deleted',
    tombstoned: 'Remote copy deleted',
    suspended: 'Author suspended'
  };
  var OUTCOME_TONES = { dismissed: 'badge-grey', deleted: 'badge-red', tombstoned: 'badge-red', suspended: 'badge-amber' };
  var OUTCOME_ICONS = { dismissed: 'ri-check-line', deleted: 'ri-close-line', tombstoned: 'ri-lock-line', suspended: 'ri-eye-off-line' };
  var VIEWS = ['open', 'resolved'];
  var LIST_VIEWS = ['open', 'resolved', 'suspended'];
  var LOGIN = {
    none: {
      title: 'Admin login required',
      text: 'You must be logged in as a wanderer superuser to review reports.',
      note: 'After logging in, come back to this page. It loads by itself.'
    },
    ended: {
      title: 'Your session ended',
      text: 'Log in again at the admin panel, then come back to this page. Your last action was not carried out.',
      note: 'After logging in, come back to this page. It loads by itself.'
    },
    forbidden: {
      title: 'This account can\'t review reports',
      text: 'Log in as a wanderer superuser.',
      note: 'After logging in, come back to this page. It loads by itself.'
    }
  };
  var FIELD_LABELS = {
    name: 'Name', username: 'Name', description: 'Description', location: 'Location', category: 'Category',
    difficulty: 'Difficulty', tags: 'Tags', distance: 'Distance', elevation_gain: 'Elevation gain',
    elevation_loss: 'Elevation loss', duration: 'Duration', date: 'Date', public: 'Visibility',
    waypoints: 'Waypoints', photos: 'Photos', gpx: 'GPX file', trail_count: 'Trails', avatar: 'Photo',
    text: 'Text', parent: 'On trail', created: 'Posted', handle: 'Handle', summary: 'Bio'
  };
  var VISIBLE_PHOTOS = 6;
  var CLAMP_LINES = 8;
  var TOAST_MS = 8000;
  var TOKEN_RENEW_MARGIN = 15000;
  var ERROR_SERVER = 'The server reported an error. Refresh the case to see what changed, then try again.';
  var ERROR_NO_ANSWER = 'No answer from the server. Refresh the case to see whether it went through.';
  var LOOKUP_ERRORS = {
    handle_invalid: 'No user with this handle is known to this server. Check the spelling, including the server name.',
    unknown_user: 'No user with this handle is known to this server. Check the spelling, including the server name.',
    instance_account: 'This is the account of the server itself. It can\'t be suspended.'
  };
  var LOOKUP_ERROR_NETWORK = 'The server could not be reached. Try again.';
  var LOOKUP_ERROR_SERVER = 'The server reported an error. Try again.';

  function has(map, key) {
    return Object.prototype.hasOwnProperty.call(map, key);
  }

  function plural(count, one, many) {
    return count + ' ' + (count === 1 ? one : many);
  }

  function tokenPayload(token) {
    try {
      var body = token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/');
      while (body.length % 4 !== 0) { body += '='; }
      return JSON.parse(atob(body));
    } catch (_) { return null; }
  }

  function capital(text) {
    return text.charAt(0).toUpperCase() + text.slice(1);
  }

  function countLine(count, one, many) {
    return count === 1 ? one : count + ' ' + many;
  }

  // The line of a suspend dialog about the open reports, in the state of the
  // lookup of their number.
  function reportsLine(app) {
    var d = app.dialog;
    if (d.countsState === 'loading') { return { text: 'Counting open reports.', type: 'loading' }; }
    if (d.countsState === 'failed') { return { text: 'Could not count the open reports.', type: 'failed' }; }
    var open = d.counts ? d.counts.open_reports : 0;
    if (open === 0) { return { text: 'There are no open reports on them.' }; }
    return {
      text: open === 1
        ? '1 open report on them and on everything they posted is closed.'
        : open + ' open reports on them and on everything they posted are closed.'
    };
  }

  // Asks again for the number of open reports on the account of a dialog, from
  // the case it was opened on or by its handle.
  async function fetchOpenReports(app) {
    var subject = app.dialog.subject;
    var found;
    if (app.dialog.from === 'case') {
      var loaded = await app.api('GET', '/moderation/api/case?kind=' + encodeURIComponent(app.caseKind) +
        '&iri=' + encodeURIComponent(app.caseIri));
      found = loaded.author ? { actor: loaded.author.id, open_reports: loaded.author.open_reports } : null;
    } else {
      var looked = await app.api('GET', '/moderation/api/lookup?handle=' + encodeURIComponent(subject.handle));
      found = { actor: looked.actor, open_reports: looked.open_reports };
    }
    if (!found || found.actor !== subject.id) { throw { status: 404, code: '', body: null }; }
    return { open_reports: found.open_reports };
  }

  function suspendDialog(local) {
    return {
      destructive: true,
      noun: 'suspension',
      counts: true,
      loadingText: 'Counting open reports',
      title: function (app) { return 'Suspend ' + app.dialog.subject.handle + '?'; },
      lead: function (app) { return app.dialog.subject.handle; },
      dismiss: function () { return 'Don\'t suspend'; },
      confirm: function () { return 'Suspend user'; },
      status: function () { return 'Suspending user'; },
      fetchCounts: fetchOpenReports,
      changedCounts: function (body) {
        return body && typeof body.open_reports === 'number' ? { open_reports: body.open_reports } : null;
      },
      lines: function (app) {
        var subject = app.dialog.subject;
        var handle = subject.handle;
        var lines;
        if (local) {
          lines = [
            { text: handle + ' can\'t sign in. Open sessions and API tokens stop working. With the right password they see "This account is suspended".' },
            { text: 'Their profile, trails, lists, comments and summit logs are hidden on this server. So are the comments and summit logs other people wrote on their trails.' },
            { text: 'Nothing is deleted. Other servers are told that the account is suspended. Newer wanderer servers then hide the account too. A server that can\'t be reached misses the message, and servers on older wanderer versions keep showing the copies they already have.' },
            reportsLine(app),
            { text: 'While suspended they can\'t delete their account. If they ask, you can delete it in the dashboard. That can\'t be undone, and other servers are told to delete the account too.' },
            { text: 'You can unsuspend them at any time. On this server, everything they posted shows again.', strong: true }
          ];
        } else {
          lines = [
            { text: 'Their profile, trails, lists, comments and summit logs are hidden on this server.' },
            { text: 'Whatever they send from ' + subject.host + ' while they are suspended is dropped. It is not delivered later, not even after you unsuspend them.' },
            { text: 'People here who follow them keep the follow. It pauses and works again after you unsuspend.' },
            { text: 'Nothing is deleted and nothing is sent to ' + subject.host + '.' },
            reportsLine(app),
            { text: 'You can unsuspend them at any time. Their content shows again on this server. What was dropped in the meantime does not come back.', strong: true }
          ];
        }
        return lines;
      },
      run: async function (app) {
        var subject = app.dialog.subject;
        var done = await app.api('POST', '/moderation/api/suspend', {
          actor: subject.id, expected_reports: app.dialog.counts.open_reports
        });
        app.closeDialog(false);
        var closed = plural(done.resolved, 'report', 'reports') + ' closed.';
        return done.outcome === 'already_suspended'
          ? subject.handle + ' was already suspended. ' + closed
          : subject.handle + ' suspended. ' + closed;
      },
      after: function (app, subject) { return app.afterSuspended(subject); }
    };
  }

  function unsuspendDialog(local) {
    return {
      destructive: false,
      noun: 'change',
      counts: false,
      title: function (app) { return 'Unsuspend ' + app.dialog.subject.handle + '?'; },
      lead: function (app) { return app.dialog.subject.handle; },
      dismiss: function () { return 'Don\'t unsuspend'; },
      confirm: function () { return 'Unsuspend user'; },
      status: function () { return 'Unsuspending user'; },
      lines: function (app) {
        var subject = app.dialog.subject;
        if (local) {
          return [
            { text: subject.handle + ' can sign in again.' },
            { text: 'On this server, their profile and everything the suspension hid is shown again.' },
            { text: 'Other servers are told that the account is active again. A server that can\'t be reached misses the message and keeps hiding the account until it next refreshes it. Servers on older wanderer versions never hid it.' },
            { text: 'Reports that were closed by the suspension stay closed.' },
            { text: 'You can suspend them again at any time.' }
          ];
        }
        var lines = [
          { text: 'Their profile and content show on this server again.' },
          { text: 'Activities from ' + subject.host + ' for them are accepted again. Anything sent while they were suspended is not replayed.' },
          { text: 'Follows of them work again.' }
        ];
        if (subject.origin) {
          lines.push({ text: subject.host + ' has also suspended them. They stay hidden until ' + subject.host + ' lifts it.' });
        }
        lines.push({ text: 'Reports that were closed by the suspension stay closed.' });
        return lines;
      },
      run: async function (app) {
        var subject = app.dialog.subject;
        var done = await app.api('POST', '/moderation/api/unsuspend', { actor: subject.id });
        app.closeDialog(false);
        if (done.outcome !== 'unsuspended') {
          return subject.handle + ' was not suspended by this server. Nothing changed.';
        }
        return subject.handle + ' unsuspended.' +
          (done.origin_suspended ? ' ' + subject.host + ' has also suspended them and has to lift that itself.' : '');
      },
      after: function (app, subject) { return app.afterUnsuspended(subject); }
    };
  }

  // The dialogs are data: what each one says and does. app is the component.
  // lines returns the list of the dialog; a line is { text, strong, sub, type }
  // where type is 'loading' or 'failed' for the lookup of numbers.
  var DIALOGS = {
    delete_local: {
      destructive: true,
      noun: 'deletion',
      title: function (app) { return 'Delete this ' + app.kindWord + '?'; },
      dismiss: function () { return 'Don\'t delete'; },
      confirm: function (app) { return 'Delete ' + app.kindWord; },
      status: function (app) { return 'Deleting ' + app.kindWord; },
      counts: false,
      lines: function (app) {
        var lines = [{ text: 'It is deleted from this server. Servers that follow ' + app.authorHandle + ' are told to delete it too.' }];
        if (app.current.kind === 'trail') {
          lines.push({ text: 'Its waypoints, photos, summit logs, comments, likes and shares are deleted with it.' });
        }
        if (app.current.kind === 'list') {
          lines.push({ text: 'Its shares are deleted with it. The trails in it are not deleted.' });
        }
        lines.push({ text: 'The open reports on it, and on anything deleted with it, are closed.' });
        lines.push({ text: 'The author and the reporters are not told.' });
        lines.push({ text: 'This can\'t be undone.', strong: true });
        return lines;
      },
      run: async function (app) {
        var done = await app.api('POST', '/moderation/api/delete', { kind: app.caseKind, iri: app.caseIri });
        app.closeDialog(false);
        return app.deleteResult(done);
      }
    },

    delete_remote: {
      destructive: true,
      noun: 'deletion',
      title: function (app) { return 'Delete this copy of the ' + app.kindWord + '?'; },
      dismiss: function () { return 'Don\'t delete'; },
      confirm: function () { return 'Delete remote copy'; },
      status: function () { return 'Deleting remote copy'; },
      counts: true,
      lines: function (app) {
        var host = app.current.host;
        var kind = app.current.kind;
        var lines = [
          { text: 'The copy is deleted from this server and locked. It can\'t come back through a visit, a sync or a message from ' + host + ' until you allow it again.' },
          { text: 'The original on ' + host + ' and the copies on other servers are not touched.' }
        ];
        var counts = app.dialog.counts;
        var items = [];
        if (kind === 'trail') {
          if (app.dialog.countsState === 'loading') {
            lines.push({ text: 'Checking what goes with the copy.', type: 'loading' });
          } else if (app.dialog.countsState === 'failed') {
            lines.push({ text: 'Could not check what goes with the copy.', type: 'failed' });
          } else if (counts) {
            items = app.countItems(counts);
            if (items.length === 0) {
              lines.push({ text: 'Nothing from users of this server is attached to it.' });
            } else {
              lines.push({ text: 'These are deleted with the copy:' });
              items.forEach(function (item) { lines.push({ text: item, sub: true }); });
            }
          }
        }
        if (kind === 'list') {
          lines.push({ text: 'Shares of the copy to users of this server are deleted with it.' });
        }
        if (counts && (counts.comments > 0 || counts.summit_logs > 0)) {
          lines.push({ text: 'Servers that received them are told to delete them.' });
        }
        lines.push({ text: 'The open reports on the copy, and on anything deleted with it, are closed.' });
        lines.push({
          text: 'You can allow the copy again later.' + (items.length > 0 ? ' The items listed above do not come back.' : ''),
          strong: true
        });
        return lines;
      },
      run: async function (app) {
        var done = await app.api('POST', '/moderation/api/delete', {
          kind: app.caseKind, iri: app.caseIri, expected: app.dialog.counts
        });
        app.closeDialog(false);
        return app.deleteResult(done);
      }
    },

    allow_again: {
      destructive: false,
      noun: 'change',
      title: function (app) { return 'Allow this ' + app.kindWord + ' again?'; },
      dismiss: function () { return 'Don\'t allow again'; },
      confirm: function () { return 'Allow again'; },
      status: function (app) { return 'Allowing ' + app.kindWord + ' again'; },
      counts: false,
      lines: function (app) {
        var kind = app.current.kind;
        var lines = [
          { text: 'The lock is lifted. Nothing is fetched right now.' },
          { text: app.comeBackSentence('for it') }
        ];
        if (kind === 'trail') {
          lines.push({ text: 'Local comments, summit logs and likes that were deleted with the copy do not come back.' });
        }
        if (kind === 'list') {
          lines.push({ text: 'Shares of the copy that were deleted with it do not come back.' });
        }
        lines.push({ text: 'You can delete the copy again at any time.' });
        return lines;
      },
      run: async function (app) {
        var done = await app.api('POST', '/moderation/api/allow-again', { kind: app.caseKind, iri: app.caseIri });
        app.closeDialog(false);
        return done.lifted ? 'Lock lifted. ' + app.comeBackSentence('') : 'The lock was already lifted. Nothing changed.';
      }
    },

    suspend_local: suspendDialog(true),
    suspend_remote: suspendDialog(false),
    unsuspend_local: unsuspendDialog(true),
    unsuspend_remote: unsuspendDialog(false)
  };

  Alpine.data('moderationApp', function () {
    return {
      token: null,
      authenticated: false,
      loginState: 'none',
      email: '',
      liveStatus: '',
      smtpEnabled: null,
      openTotal: null,

      screen: 'queue',
      view: 'open',
      offset: 0,
      queue: { items: [], total: 0 },
      queueView: '',
      queueLoaded: false,
      suspended: { items: [], total: 0 },
      suspendedLoaded: false,
      lookupHandle: '',
      lookup: { busy: false, error: '', result: null, run: 0 },
      pendingFocus: '',
      openedKey: '',

      loading: false,
      loadError: false,
      sequence: 0,

      caseKey: '',
      caseKind: '',
      caseIri: '',
      current: null,
      busy: '',
      actionError: '',
      result: '',
      newReports: 0,
      toastHeld: false,
      toastTimer: null,
      openReports: null,

      clampable: {},
      expanded: {},
      reveal: {},
      imageTries: {},
      imageGone: {},
      photosShown: false,
      fileToken: '',
      tokenTimer: null,

      dialog: { open: false, kind: '', busy: false, error: '', counts: null, countsState: 'idle', opener: null, from: '', subject: null },
      countsRun: 0,

      init() {
        var self = this;
        this.readToken();
        window.addEventListener('hashchange', function () { self.route(); });
        window.addEventListener('resize', function () { self.measureClamps(); });
        this.$watch('result', function () { self.armToast(); });
        this.$watch('newReports', function () { self.armToast(); });
        window.addEventListener('storage', function (event) {
          if (event.key !== null && event.key !== TOKEN_KEY) { return; }
          self.readToken();
          self.route();
        });
        this.route();
      },

      readToken() {
        this.token = null;
        this.authenticated = false;
        this.email = '';
        var stored = localStorage.getItem(TOKEN_KEY);
        if (!stored) { this.loginState = 'none'; return; }
        var parsed = null;
        try { parsed = JSON.parse(stored); } catch (_) { }
        if (!parsed || !parsed.token) { this.loginState = 'none'; return; }
        var payload = tokenPayload(parsed.token);
        if (!payload || (payload.exp && Date.now() / 1000 > payload.exp)) { this.loginState = 'ended'; return; }
        this.token = parsed.token;
        this.email = (parsed.record && parsed.record.email) || '';
        this.authenticated = true;
      },

      endSession(state) {
        this.authenticated = false;
        this.loginState = state;
        this.busy = '';
      },

      // Sends a request with the superuser token and returns the parsed answer.
      // A refused request throws { status, code, body }; status 0 means that no
      // answer arrived. A 401 or 403 also replaces the page by the signed-out card.
      async api(method, path, body) {
        var options = { method: method, headers: { 'Authorization': this.token } };
        if (body !== undefined) {
          options.headers['Content-Type'] = 'application/json';
          options.body = JSON.stringify(body);
        }
        var res;
        try {
          res = await fetch(path, options);
        } catch (_) {
          throw { status: 0, code: 'network', body: null };
        }
        var parsed = null;
        try { parsed = await res.json(); } catch (_) { }
        if (res.status === 401) { this.endSession('ended'); }
        if (res.status === 403) { this.endSession('forbidden'); }
        if (!res.ok) {
          throw { status: res.status, code: parsed && parsed.code ? parsed.code : '', body: parsed };
        }
        return parsed;
      },

      endedSession(error) { return error.status === 401 || error.status === 403; },

      get loginTitle() { return LOGIN[this.loginState].title; },
      get loginText() { return LOGIN[this.loginState].text; },
      get loginNote() { return LOGIN[this.loginState].note; },

      // ── Routing ────────────────────────────────────────
      // The location hash holds the screen, so the back button and a reload work.
      parseHash() {
        var hash = window.location.hash;
        var parts = hash.replace(/^#\//, '').split('/');
        if (parts[0] === 'case' && parts.length >= 4 && has(KIND_WORDS, parts[2]) && VIEWS.indexOf(parts[1]) >= 0) {
          var iri = '';
          try { iri = decodeURIComponent(parts.slice(3).join('/')); } catch (_) { }
          if (iri) { return { screen: 'case', view: parts[1], kind: parts[2], iri: iri }; }
        }
        if (LIST_VIEWS.indexOf(parts[0]) >= 0 && parts.length <= 2) {
          var offset = 0;
          if (parts.length === 2) {
            if (!/^\d+$/.test(parts[1])) { return { screen: 'queue', view: 'open', offset: 0, invalid: true }; }
            offset = parseInt(parts[1], 10);
          }
          return { screen: parts[0] === 'suspended' ? 'suspended' : 'queue', view: parts[0], offset: offset };
        }
        return { screen: 'queue', view: 'open', offset: 0, invalid: hash !== '' && hash !== '#' };
      },

      route() {
        if (!this.authenticated) { return; }
        var target = this.parseHash();
        if (target.invalid) { history.replaceState(null, '', '#/open'); }
        var previousScreen = this.screen;
        var previousOffset = this.offset;
        this.closeDialog(false);
        this.view = target.view;
        this.loadState();
        if (target.screen === 'case') {
          var key = target.kind + ' ' + target.iri;
          this.current = null;
          this.screen = 'case';
          this.resetCase();
          this.caseKey = key;
          this.caseKind = target.kind;
          this.caseIri = target.iri;
          this.loadCase(true);
          return;
        }
        this.caseKey = '';
        this.current = null;
        this.result = '';
        this.screen = target.screen;
        this.offset = target.offset;
        if (target.screen === 'suspended') {
          if (previousOffset !== target.offset || previousScreen === 'case' || previousScreen === 'gone') { this.pendingFocus = 'first'; }
          this.loadSuspended();
          return;
        }
        if (previousScreen === 'case' || previousScreen === 'gone') {
          this.pendingFocus = this.openedKey || 'first';
        } else if (previousOffset !== target.offset) {
          this.pendingFocus = 'first';
        }
        this.loadQueue();
      },

      resetCase() {
        this.result = '';
        this.newReports = 0;
        this.actionError = '';
        this.openReports = null;
        this.reveal = {};
        this.imageTries = {};
        this.imageGone = {};
        this.expanded = {};
        this.clampable = {};
        this.photosShown = false;
      },

      refresh() {
        this.loadState();
        if (this.screen === 'queue') {
          this.loadQueue();
        } else if (this.screen === 'suspended') {
          this.result = '';
          this.loadSuspended();
        } else {
          this.resetCase();
          this.loadCase(false);
        }
      },

      async loadState() {
        try {
          var state = await this.api('GET', '/moderation/api/state');
          this.smtpEnabled = state.smtp_enabled;
          this.openTotal = state.open_count;
        } catch (_) { }
      },

      async loadQueue() {
        var id = ++this.sequence;
        if (this.queueView !== this.view) {
          this.queue = { items: [], total: 0 };
          this.queueLoaded = false;
        }
        this.loading = true;
        this.loadError = false;
        try {
          var page = await this.api('GET', '/moderation/api/queue?view=' + this.view + '&offset=' + this.offset);
          if (id !== this.sequence) { return; }
          if (page.items.length === 0 && page.total > 0 && this.offset > 0) {
            var last = Math.floor((page.total - 1) / PAGE_SIZE) * PAGE_SIZE;
            history.replaceState(null, '', '#/' + this.view + (last > 0 ? '/' + last : ''));
            this.offset = last;
            this.pendingFocus = 'first';
            this.loading = false;
            this.loadQueue();
            return;
          }
          this.queue = page;
          this.queueView = this.view;
          this.queueLoaded = true;
          this.liveStatus = this.pagerVisible
            ? this.pagerText
            : plural(page.total, 'case', 'cases') + (this.view === 'open' ? ' open' : ' resolved');
          await this.$nextTick();
          this.applyPendingFocus();
        } catch (error) {
          if (id === this.sequence && !this.endedSession(error)) { this.loadError = true; this.liveStatus = 'Could not load'; }
        } finally {
          if (id === this.sequence) { this.loading = false; }
        }
      },

      async loadSuspended() {
        var id = ++this.sequence;
        this.loading = true;
        this.loadError = false;
        try {
          var page = await this.api('GET', '/moderation/api/suspended?offset=' + this.offset);
          if (id !== this.sequence) { return; }
          if (page.items.length === 0 && page.total > 0 && this.offset > 0) {
            var last = Math.floor((page.total - 1) / PAGE_SIZE) * PAGE_SIZE;
            history.replaceState(null, '', '#/suspended' + (last > 0 ? '/' + last : ''));
            this.offset = last;
            this.pendingFocus = 'first';
            this.loading = false;
            return this.loadSuspended();
          }
          this.suspended = page;
          this.suspendedLoaded = true;
          this.liveStatus = this.pagerVisible
            ? this.pagerText
            : plural(page.total, 'suspended user', 'suspended users');
          await this.$nextTick();
          this.applyPendingFocus();
        } catch (error) {
          if (id === this.sequence && !this.endedSession(error)) { this.loadError = true; this.liveStatus = 'Could not load'; }
        } finally {
          if (id === this.sequence) { this.loading = false; }
        }
      },

      // Moves focus to the row that was opened, else to the first row, else to
      // the title of the empty state, so focus never drops to the page.
      applyPendingFocus() {
        var wanted = this.pendingFocus;
        this.pendingFocus = '';
        if (!wanted) { return; }
        var self = this;
        if (this.screen === 'suspended') {
          this.focusSoon(function () {
            return self.$root.querySelector('.suspended-row .btn') || document.getElementById('suspended-help');
          });
          return;
        }
        this.focusSoon(function () {
          var rows = self.$root.querySelectorAll('.queue-row');
          if (wanted !== 'first') {
            for (var i = 0; i < rows.length; i++) {
              if (rows[i].getAttribute('data-row') === wanted) { return rows[i]; }
            }
          }
          return rows.length > 0 ? rows[0] : self.$refs.emptyTitle;
        });
      },

      // Focuses what find returns as soon as it is shown. Elements that Alpine
      // has just rendered or revealed need a moment before they accept focus.
      focusSoon(find) {
        var attempts = 0;
        var attempt = function () {
          var element = find();
          if (element && element.offsetParent !== null) {
            element.focus();
            if (document.activeElement === element) { return; }
          }
          if (++attempts < 30) { requestAnimationFrame(attempt); }
        };
        attempt();
      },

      async loadCase(focusTitle) {
        var id = ++this.sequence;
        this.loading = true;
        this.loadError = false;
        try {
          var found = await this.api('GET', '/moderation/api/case?kind=' + encodeURIComponent(this.caseKind) +
            '&iri=' + encodeURIComponent(this.caseIri));
          if (id !== this.sequence) { return; }
          this.current = found;
          this.keepOpenReport();
          this.screen = 'case';
          this.liveStatus = 'Case loaded';
          this.afterCaseRender();
          if (focusTitle) {
            var self = this;
            await this.$nextTick();
            this.focusSoon(function () { return self.$refs.title; });
          }
        } catch (error) {
          if (id !== this.sequence || this.endedSession(error)) { return; }
          if (error.status === 404) {
            this.current = null;
            this.screen = 'gone';
            this.liveStatus = 'This case no longer exists';
            return;
          }
          this.loadError = true;
          this.liveStatus = 'Could not load';
        } finally {
          if (id === this.sequence) { this.loading = false; }
        }
      },

      showView(view) { window.location.hash = '#/' + view; },

      openCase(row) {
        this.openedKey = this.rowKey(row);
        window.location.hash = '#/case/' + this.view + '/' + row.kind + '/' + encodeURIComponent(row.iri);
      },

      backToList() {
        window.location.hash = '#/' + this.view + (this.offset > 0 ? '/' + this.offset : '');
      },

      previousPage() { window.location.hash = '#/' + this.view + '/' + Math.max(0, this.offset - PAGE_SIZE); },
      nextPage() { window.location.hash = '#/' + this.view + '/' + (this.offset + PAGE_SIZE); },

      closeWindow() {
        window.close();
        setTimeout(function () { window.location.href = '/_/'; }, 150);
      },

      // ── Queue ──────────────────────────────────────────
      get sortNote() { return this.view === 'open' ? 'Oldest report first.' : 'Most recently resolved first.'; },
      get queueEmpty() { return this.queueLoaded && !this.loadError && this.queue.items.length === 0; },
      get emptyTitle() { return this.view === 'open' ? 'No open reports' : 'No resolved reports'; },
      get emptyText() {
        return this.view === 'open'
          ? 'Nothing to review. New reports appear after you refresh.'
          : 'Resolved reports stay until the reporter\'s or the reported account is deleted. Their saved copies are deleted 30 days after resolving.';
      },
      get pagedList() { return this.screen === 'suspended' ? this.suspended : this.queue; },
      get pagerVisible() { return this.pagedList.total > PAGE_SIZE; },
      get hasNextPage() { return this.offset + PAGE_SIZE < this.pagedList.total; },
      get pagerText() {
        var list = this.pagedList;
        var last = Math.min(this.offset + list.items.length, list.total);
        return 'Showing ' + (this.offset + 1) + ' to ' + last + ' of ' + list.total;
      },

      rowKey(row) { return row.kind + ' ' + row.iri; },
      typeLabel(kind) { return has(TYPE_LABELS, kind) ? TYPE_LABELS[kind] : kind; },
      rowTitle(row) { return row.title || 'No name'; },
      rowAuthor(row) { return row.author ? 'by ' + row.author.handle : 'by an unknown author'; },
      byLine(person) { return person ? 'by ' + person.handle : ''; },
      categoryLabel(category) { return has(CATEGORY_LABELS, category) ? CATEGORY_LABELS[category] : category; },
      outcomeLabel(action) { return has(OUTCOME_LABELS, action) ? OUTCOME_LABELS[action] : 'Resolved'; },

      reportsLine(row) {
        var names = row.categories.map(function (category) { return CATEGORY_LABELS[category] || category; });
        return plural(row.report_count, 'report', 'reports') + ': ' + names.join(', ');
      },

      rowTime(row) { return this.view === 'resolved' ? row.resolved_at : row.oldest; },

      rowAge(row) {
        var age = this.ageText(this.rowTime(row));
        return this.view === 'resolved' ? 'Resolved ' + age : age;
      },

      ageText(iso) {
        var then = Date.parse(iso);
        if (isNaN(then)) { return ''; }
        var seconds = Math.max(0, (Date.now() - then) / 1000);
        if (seconds < 60) { return 'just now'; }
        var minutes = Math.floor(seconds / 60);
        if (minutes < 60) { return minutes + ' min ago'; }
        var hours = Math.floor(minutes / 60);
        if (hours < 24) { return hours + ' h ago'; }
        var days = Math.floor(hours / 24);
        if (days <= 30) { return plural(days, 'day', 'days') + ' ago'; }
        return new Date(then).toLocaleDateString();
      },

      fullTime(iso) { return new Date(iso).toLocaleString(); },

      // ── Case ───────────────────────────────────────────
      get backLabel() { return this.view === 'resolved' ? 'Back to resolved cases' : 'Back to open cases'; },

      get caseTitle() {
        var found = this.current;
        var name = found.title || 'No name';
        var handle = found.author ? found.author.handle : 'an unknown author';
        if (found.kind === 'trail') { return 'Trail: ' + name; }
        if (found.kind === 'list') { return 'List: ' + name; }
        if (found.kind === 'summit_log') { return 'Summit log by ' + handle; }
        if (found.kind === 'comment') { return 'Comment by ' + handle; }
        return 'Profile: ' + (found.author ? found.author.handle : name);
      },

      get reportsHeading() { return 'Reports (' + this.current.reports.length + ')'; },
      reportTitle(index) { return 'Report ' + (index + 1); },
      reportTitleId(report) { return 'report-title-' + report.id; },
      reportToggleId(report) { return 'report-toggle-' + report.id; },
      reportBodyId(report) { return 'report-body-' + report.id; },
      isReportOpen(report) { return !!this.openReports && !!this.openReports[report.id]; },
      hasChangedRows(report) { return !!report.changed && report.changed.length > 0; },

      // When a case is first shown, its first open report is expanded, or its
      // first report when none is open. Later reloads keep what the moderator
      // expanded or collapsed.
      keepOpenReport() {
        if (this.openReports) { return; }
        var reports = this.current.reports;
        var first = reports.filter(function (report) { return report.status === 'open'; })[0] || reports[0];
        var shown = {};
        if (first) { shown[first.id] = true; }
        this.openReports = shown;
      },

      setReportOpen(id, open) {
        var shown = Object.assign({}, this.openReports || {});
        if (open) { shown[id] = true; } else { delete shown[id]; }
        this.openReports = shown;
        var self = this;
        this.$nextTick(function () { requestAnimationFrame(function () { self.measureClamps(); }); });
      },

      toggleReport(report) { this.setReportOpen(report.id, !this.isReportOpen(report)); },
      reporterLine(report) {
        var reporter = report.reporter;
        if (report.source === 'server') {
          if (!reporter) { return 'from an unknown server'; }
          return reporter.is_server ? 'from ' + reporter.host : 'from ' + reporter.host + ', sent by ' + reporter.handle;
        }
        return reporter ? 'by ' + reporter.handle : 'by an unknown reporter';
      },
      reportFullTime(report) { return '(' + this.fullTime(report.created) + ')'; },
      resolvedLine(report) { return this.outcomeLabel(report.action) + ' · ' + this.ageText(report.resolved_at); },

      get resolveSentence() {
        var author = this.current.author;
        return 'Closes the ' + plural(this.current.open_count, 'open report', 'open reports') + ' on this ' +
          KIND_WORDS[this.current.kind] + '. Nothing is deleted or hidden.' +
          (author && author.suspended_here ? ' ' + author.handle + ' stays suspended.' : '');
      },

      get newReportsText() {
        return plural(this.newReports, 'new report', 'new reports') + ' arrived while you were reading and still open.';
      },


      get authorLine() {
        var author = this.current.author;
        if (!author) { return 'by an unknown author'; }
        return this.current.kind === 'actor' ? author.handle : 'by ' + author.handle;
      },

      get showAuthorReach() { return this.current.kind !== 'actor' && !!this.current.author; },
      get authorReach() {
        if (!this.current.author) { return ''; }
        return plural(this.current.author.open_reports, 'open report', 'open reports') + ' on this author and their content';
      },

      // The server only sends dashboard addresses; anything else is dropped.
      safeUrl(url) { return /^\/_\//.test(url || '') ? url : ''; },

      get goneText() {
        return 'This ' + KIND_WORDS[this.current.kind] + ' is not on this server any more. It may have been deleted by its author, removed by the origin server, or deleted by an admin.';
      },

      get savedCaption() {
        return this.current.last_saved ? 'Saved when it was reported, ' + this.fullTime(this.current.last_saved.taken_at) + '.' : '';
      },

      // ── Fields ─────────────────────────────────────────
      fieldLabel(key) { return has(FIELD_LABELS, key) ? FIELD_LABELS[key] : key; },

      number(value) { return value.toLocaleString(undefined, { maximumFractionDigits: 1 }); },

      duration(seconds) {
        var minutes = Math.round(seconds / 60);
        if (minutes < 1) { return Math.round(seconds) + ' s'; }
        var hours = Math.floor(minutes / 60);
        return hours > 0 ? hours + ' h ' + (minutes % 60) + ' min' : minutes + ' min';
      },

      formatField(key, value) {
        switch (key) {
          case 'public': return value ? 'Public' : 'Private';
          case 'tags': return value.join(', ');
          case 'distance': return value >= 1000 ? this.number(value / 1000) + ' km' : this.number(value) + ' m';
          case 'elevation_gain':
          case 'elevation_loss': return this.number(value) + ' m';
          case 'duration': return this.duration(value);
          case 'date': return new Date(value).toLocaleDateString(undefined, { timeZone: 'UTC' });
          case 'created': return this.fullTime(value);
          case 'trail_count': return String(value);
          case 'photos': return value === 0 ? 'No photos' : plural(value, 'photo', 'photos');
          case 'avatar': return value === 0 ? 'No photo' : plural(value, 'photo', 'photos');
          case 'waypoints':
            var lines = String(value).split('\n');
            return plural(parseInt(lines[0], 10) || 0, 'waypoint', 'waypoints') + (lines.length > 1 ? '\n' + lines.slice(1).join('\n') : '');
          case 'name':
          case 'username': return value === '' ? 'No name' : value;
          case 'text': return value === '' ? 'Empty' : value;
          default: return String(value);
        }
      },

      rowsOf(fields, prefix) {
        var self = this;
        return fields.map(function (field) {
          return { id: prefix + field.key, key: field.key, label: self.fieldLabel(field.key), text: self.formatField(field.key, field.value) };
        });
      },

      get nowRows() { return this.current.current ? this.rowsOf(this.current.current.fields, 'now-') : []; },
      get savedRows() { return this.current.last_saved ? this.rowsOf(this.current.last_saved.fields, 'saved-') : []; },
      changedRows(report) { return this.rowsOf(report.changed, 'report-' + report.id + '-'); },

      markupOnlyLine(key) { return this.fieldLabel(key) + ': the text is the same, but its formatting or a link target changed.'; },
      tooLongLine(key) { return this.fieldLabel(key) + ': too long to compare here.'; },

      commentId(report) { return 'comment-' + report.id; },

      // ── Long text ──────────────────────────────────────
      // A block longer than eight lines is cut and gets a button. Only the
      // browser knows the number of lines, so the blocks are measured once they
      // are on screen.
      clampClass(id) { return this.expanded[id] ? '' : 'clamp-8'; },
      isClampable(id) { return !!this.clampable[id]; },
      isExpanded(id) { return !!this.expanded[id]; },
      clampLabel(id) { return this.expanded[id] ? 'Show less' : 'Show all'; },
      toggleClamp(id) { this.expanded[id] = !this.expanded[id]; },

      measureClamps() {
        var found = {};
        var blocks = document.querySelectorAll('[data-clamp]');
        for (var i = 0; i < blocks.length; i++) {
          var id = blocks[i].getAttribute('data-clamp');
          if (this.expanded[id]) { found[id] = true; continue; }
          var style = getComputedStyle(blocks[i]);
          var line = parseFloat(style.lineHeight) || parseFloat(style.fontSize) * 1.5;
          if (blocks[i].scrollHeight > line * CLAMP_LINES + 1) { found[id] = true; }
        }
        this.clampable = found;
      },

      async afterCaseRender() {
        await this.$nextTick();
        var self = this;
        requestAnimationFrame(function () { self.measureClamps(); });
        if (document.fonts) { document.fonts.ready.then(function () { self.measureClamps(); }); }
        if (this.imageFiles.length > 0) { this.ensureFileToken(false); }
      },

      // ── Images ─────────────────────────────────────────
      get photoFiles() { return this.current.current ? this.current.current.photos : []; },
      get visiblePhotos() { return this.photosShown ? this.photoFiles : this.photoFiles.slice(0, VISIBLE_PHOTOS); },
      get hiddenPhotoCount() { return this.photosShown ? 0 : Math.max(0, this.photoFiles.length - VISIBLE_PHOTOS); },
      get morePhotosLabel() { return 'Show ' + plural(this.hiddenPhotoCount, 'more photo', 'more photos'); },
      get photoLabel() { return this.current.kind === 'trail' || this.current.kind === 'summit_log' ? 'Photos' : 'Photo'; },
      get remotePhotoText() {
        return 'The photo is hosted on ' + this.current.posted_image_host + ' and is not loaded here. Open the profile on the website to see it.';
      },
      showAllPhotos() { this.photosShown = true; },

      // Every image the case can show: the visible photos and the reporters' pictures.
      get imageFiles() {
        if (!this.current) { return []; }
        var files = this.visiblePhotos.slice();
        this.current.reports.forEach(function (report) { if (report.attachment) { files.push(report.attachment); } });
        return files;
      },

      imageKey(file) { return file.collection + '/' + file.record + '/' + file.file; },
      photoAlt(file, index) { return this.isRevealed(file) ? 'Photo ' + (index + 1) : ''; },
      isRevealed(file) { return !!this.reveal[this.imageKey(file)]; },
      revealImage(file) { this.reveal[this.imageKey(file)] = true; },
      hideImage(file) { this.reveal[this.imageKey(file)] = false; },
      imageMissing(file) { return !!this.imageGone[this.imageKey(file)]; },
      thumbClass(file) { return this.isRevealed(file) ? '' : 'thumb-blurred'; },

      imageSrc(file, thumb) {
        var key = this.imageKey(file);
        if (!this.fileToken || this.imageGone[key]) { return null; }
        var tries = this.imageTries[key] || 0;
        return '/api/files/' + encodeURIComponent(file.collection) + '/' + encodeURIComponent(file.record) + '/' +
          encodeURIComponent(file.file) + '?' + (thumb ? 'thumb=100x100&' : '') + 'token=' + encodeURIComponent(this.fileToken) +
          (tries > 0 ? '&retry=' + tries : '');
      },

      // A picture that does not load gets one more try with a fresh token; a
      // second failure replaces it by a box of the same size.
      async imageFailed(file) {
        var key = this.imageKey(file);
        if (this.imageGone[key]) { return; }
        var tries = (this.imageTries[key] || 0) + 1;
        this.imageTries[key] = tries;
        if (tries >= 2) { this.imageGone[key] = true; return; }
        await this.ensureFileToken(true);
      },

      // Keeps one file token in memory. It is asked for when the first picture
      // of a case needs it and renewed shortly before it runs out.
      async ensureFileToken(renew) {
        if (this.fileToken && !renew) { return; }
        try {
          var answer = await this.api('POST', '/api/files/token');
          this.fileToken = answer.token;
        } catch (_) { return; }
        var payload = tokenPayload(this.fileToken);
        clearTimeout(this.tokenTimer);
        if (payload && payload.exp) {
          var self = this;
          var wait = Math.max(1000, payload.exp * 1000 - Date.now() - TOKEN_RENEW_MARGIN);
          this.tokenTimer = setTimeout(function () {
            if (self.current && self.imageFiles.length > 0) { self.ensureFileToken(true); } else { self.fileToken = ''; }
          }, wait);
        }
      },

      goToActions() {
        var heading = document.getElementById('actions-title');
        if (heading) {
          heading.scrollIntoView({ block: 'start' });
          heading.focus();
        }
      },

      // ── Actions ────────────────────────────────────────
      // Runs one action: all action buttons wait while it runs, a refusal is
      // said in words under the Actions heading, and after a success the case is
      // read again, the result shows in the toast and the focus moves to the
      // Actions heading, so the page does not jump. fn returns the
      // sentence to show, or throws what api throws. A caller that does not act on
      // a case passes after, which takes the place of reading the case again.
      async runAction(name, fn, onError, after) {
        if (this.busy !== '') { return false; }
        this.busy = name;
        this.actionError = '';
        try {
          this.result = await fn();
        } catch (error) {
          if (this.endedSession(error)) { return false; }
          if (error.status === 404 && this.screen === 'case') {
            this.current = null;
            this.screen = 'gone';
            return false;
          }
          if (!onError || !(await onError(error))) {
            this.actionError = error.status === 0 ? ERROR_NO_ANSWER : ERROR_SERVER;
          }
          return false;
        } finally {
          this.busy = '';
        }
        if (after) {
          await after();
          return true;
        }
        await this.loadCase(false);
        this.loadState();
        await this.$nextTick();
        this.focusFirst('actions-title');
        return true;
      },

      // Focuses the first of the elements named by id that exists on the page.
      focusFirst() {
        var ids = arguments;
        this.focusSoon(function () {
          for (var i = 0; i < ids.length; i++) {
            var element = document.getElementById(ids[i]);
            if (element && element.offsetParent !== null) { return element; }
          }
          return null;
        });
      },

      isBusy(name) { return this.busy === name; },

      resolve() {
        var self = this;
        return this.runAction('resolve', async function () {
          var done = await self.api('POST', '/moderation/api/resolve', {
            kind: self.caseKind, iri: self.caseIri, seen_until: self.current.seen_until
          });
          self.newReports = done.still_open;
          if (done.resolved === 0) { return 'These reports were already resolved. Nothing changed.'; }
          return 'Resolved without action. ' + plural(done.resolved, 'report', 'reports') + ' closed.';
        });
      },

      reopenCase() {
        var self = this;
        return this.runAction('reopen', async function () {
          var done = await self.api('POST', '/moderation/api/reopen', { kind: self.caseKind, iri: self.caseIri });
          if (done.already_open) { return 'This case already has open reports. Nothing changed.'; }
          return 'Case reopened. ' + plural(done.reopened, 'report is', 'reports are') + ' open again. ' +
            'Nothing that was done to the content was undone.';
        });
      },

      // The reports that the last decision closed, as reopenCase opens them:
      // one per reporter and category.
      get reopenCount() {
        var reports = this.current.reports;
        var last = '';
        reports.forEach(function (report) { if (report.status === 'resolved' && report.resolved_at > last) { last = report.resolved_at; } });
        var taken = {};
        return reports.filter(function (report) {
          var key = (report.reporter ? report.reporter.id : '') + '\u0000' + report.category;
          if (report.status !== 'resolved' || report.resolved_at !== last || taken[key]) { return false; }
          taken[key] = true;
          return true;
        }).length;
      },

      get reopenSentence() {
        return 'Opens the ' + plural(this.reopenCount, 'report', 'reports') + ' closed by the last decision again. ' +
          'Nothing that was done to the content is undone.';
      },

      // What happened to the case, from its open reports or else from the
      // reports that the last decision closed.
      get caseOutcome() {
        var found = this.current;
        if (found.open_count > 0) { return { label: 'Open', tone: 'badge-blue', icon: 'ri-flag-line', time: '' }; }
        var last = null;
        found.reports.forEach(function (report) {
          if (report.status === 'resolved' && (!last || report.resolved_at > last.resolved_at)) { last = report; }
        });
        if (!last) { return { label: '', tone: '', icon: '', time: '' }; }
        return { label: this.outcomeLabel(last.action), tone: OUTCOME_TONES[last.action] || 'badge-grey',
          icon: OUTCOME_ICONS[last.action] || 'ri-check-line', time: this.ageText(last.resolved_at) };
      },

      get busyText() {
        if (this.busy === 'resolve') { return 'Resolving reports'; }
        return this.busy === 'reopen' ? 'Reopening the case' : '';
      },

      // ── Suspend and lift ───────────────────────────────
      get canSuspend() { return !!this.current.author && !this.current.author.suspended_here; },
      get canUnsuspend() { return !!this.current.author && this.current.author.suspended_here; },

      get suspendSentence() {
        var author = this.current.author;
        var closes = ' Closes ' + plural(author.open_reports, 'open report', 'open reports') + ' on them and their content.';
        if (author.is_local) {
          return author.handle + ' can\'t sign in and everything they posted is hidden. Nothing is deleted. You can undo it.' + closes;
        }
        return 'Hides ' + author.handle + ' and everything from them on this server. Nothing is deleted and nothing is sent to ' +
          author.host + '. You can undo it.' + closes;
      },

      get unsuspendSentence() {
        var author = this.current.author;
        return 'Shows ' + author.handle + ' and their content again.' +
          (author.suspended_by_origin ? ' ' + author.host + ' has also suspended them and has to lift that itself.' : '');
      },

      subjectOfAuthor(author) {
        return { id: author.id, handle: author.handle, host: author.host, isLocal: author.is_local, origin: author.suspended_by_origin };
      },

      subjectOfEntry(entry) {
        return { id: entry.actor, handle: entry.handle, host: entry.host, isLocal: entry.is_local, origin: entry.origin };
      },

      openSuspend(event) {
        var author = this.current.author;
        this.openDialog(author.is_local ? 'suspend_local' : 'suspend_remote', event, 'case', this.subjectOfAuthor(author));
      },

      openUnsuspend(event) {
        var author = this.current.author;
        this.openDialog(author.is_local ? 'unsuspend_local' : 'unsuspend_remote', event, 'case', this.subjectOfAuthor(author));
      },

      get dashboardUrl() {
        var author = this.current.author;
        return author ? this.safeUrl(author.dashboard_url) : '';
      },
      get dashboardLabel() { return this.current.kind === 'actor' ? 'Edit user in dashboard' : 'Open author in dashboard'; },
      get dashboardSentence() {
        return this.current.kind === 'actor'
          ? 'Change their name, photo or bio in the dashboard.'
          : 'Look at their account record in the dashboard.';
      },

      // ── Delete and lock ────────────────────────────────
      get kindWord() { return KIND_WORDS[this.current.kind]; },
      get authorHandle() { return this.current.author ? this.current.author.handle : 'its author'; },

      get canDeleteLocal() {
        var found = this.current;
        return found.exists && found.is_local && found.kind !== 'actor';
      },
      get canDeleteRemote() {
        var found = this.current;
        return found.exists && !found.is_local && found.kind !== 'actor';
      },
      get canAllowAgain() {
        var found = this.current;
        return found.locked && found.open_count === 0 && found.kind !== 'actor';
      },

      get deleteLocalLabel() { return 'Delete ' + this.kindWord; },
      get deleteLocalSentence() {
        return 'Deletes the ' + this.kindWord + ' from this server and tells other servers to delete it, as when its author deletes it. ' +
          'Closes the open reports on it. This can\'t be undone.';
      },
      get deleteRemoteSentence() {
        return 'Removes this copy from this server and locks it, so it can\'t come back. The original on ' + this.current.host +
          ' stays. Closes the open reports on it. You can allow it again later.';
      },
      get allowAgainSentence() {
        var found = this.current;
        var host = found.host;
        if (found.kind === 'trail') {
          return 'Lifts the lock. The trail can come back when someone opens it here or ' + host + ' sends an update. ' +
            'Local comments, summit logs and likes that were deleted with it do not come back.';
        }
        if (found.kind === 'list') {
          return 'Lifts the lock. The list can come back when someone opens it here or ' + host + ' sends an update. ' +
            'Shares of it that were deleted with it do not come back.';
        }
        return 'Lifts the lock. The ' + this.kindWord + ' comes back only with the next sync of its trail or when ' + host + ' sends an update.';
      },

      // How the object returns once its lock is lifted. suffix is added to the
      // update for the sentence of the dialog.
      comeBackSentence(suffix) {
        var word = this.kindWord;
        var host = this.current.host;
        var update = suffix ? ' sends an update ' + suffix + '.' : ' sends an update.';
        if (this.current.kind === 'trail' || this.current.kind === 'list') {
          return 'The ' + word + ' can come back when someone opens it here or ' + host + update;
        }
        return 'The ' + word + ' comes back only with the next sync of its trail or when ' + host + update;
      },

      // The numbers of a remote copy as lines, those above zero only.
      countItems(counts) {
        var items = [];
        if (counts.comments > 0) {
          items.push(countLine(counts.comments, '1 comment from a user of this server', 'comments from users of this server'));
        }
        if (counts.summit_logs > 0) {
          items.push(countLine(counts.summit_logs, '1 summit log from a user of this server', 'summit logs from users of this server'));
        }
        if (counts.likes > 0) {
          items.push(countLine(counts.likes, '1 like from a user of this server', 'likes from users of this server'));
        }
        if (counts.lists > 0) {
          items.push(countLine(counts.lists, '1 list of a user of this server that contains it', 'lists of users of this server that contain it'));
        }
        if (counts.remote_comments > 0) {
          items.push(countLine(counts.remote_comments, '1 comment from a user of another server', 'comments from users of other servers'));
        }
        return items;
      },

      deleteResult(done) {
        var closed = plural(done.resolved, 'report', 'reports') + ' closed.';
        if (done.outcome === 'tombstoned') {
          return 'Copy deleted and locked. ' + closed + ' You can allow it again from this case.';
        }
        if (done.outcome === 'already_deleted') {
          return 'The ' + this.kindWord + ' was already deleted. ' + closed;
        }
        return capital(this.kindWord) + ' deleted. ' + closed;
      },

      // ── Dialogs ────────────────────────────────────────
      get dialogSpec() { return this.dialog.open ? DIALOGS[this.dialog.kind] : null; },
      get dialogTitle() { return this.dialogSpec ? this.dialogSpec.title(this) : ''; },
      get dialogDismiss() { return this.dialogSpec ? this.dialogSpec.dismiss(this) : ''; },
      get dialogConfirm() { return this.dialogSpec ? this.dialogSpec.confirm(this) : ''; },
      get dialogLines() {
        if (!this.dialogSpec) { return []; }
        return this.dialogSpec.lines(this).map(function (line, index) {
          return { id: index + ':' + line.text, text: line.text, strong: !!line.strong, sub: !!line.sub, type: line.type || 'text' };
        });
      },
      get dialogLead() {
        var found = this.current;
        if (this.dialogSpec && this.dialogSpec.lead) { return this.dialogSpec.lead(this); }
        if (!this.dialog.open || !found) { return ''; }
        return '"' + (found.title || 'No name') + '" by ' + this.authorHandle;
      },
      get dialogIcon() { return this.dialogSpec && !this.dialogSpec.destructive ? 'ri-information-line' : 'ri-error-warning-line'; },
      get dialogIconClass() { return this.dialogSpec && !this.dialogSpec.destructive ? 'modal-icon-accent' : ''; },
      get dialogConfirmClass() { return this.dialogSpec && !this.dialogSpec.destructive ? 'btn-primary' : 'btn-danger'; },
      get dialogCanConfirm() {
        var d = this.dialog;
        if (!this.dialogSpec || d.busy) { return false; }
        return !this.dialogSpec.counts || d.countsState === 'ready';
      },
      get dialogStatus() {
        var d = this.dialog;
        if (!this.dialogSpec) { return ''; }
        if (d.busy) { return this.dialogSpec.status(this); }
        return d.countsState === 'loading' ? this.dialogSpec.loadingText || 'Checking what goes with the copy' : '';
      },
      lineClass(line) {
        if (line.type === 'loading') { return 'dialog-status'; }
        if (line.type === 'failed') { return 'dialog-status dialog-failed'; }
        return (line.sub ? 'dialog-sub' : '') + (line.strong ? ' dialog-strong' : '');
      },

      // The open dialog takes the focus, and the page behind it is inert.
      // from is where the dialog was opened ('case', 'list' or 'lookup'); an
      // account dialog carries the account it is about as subject.
      openDialog(kind, event, from, subject) {
        if (this.busy !== '' || (!subject && !this.current)) { return; }
        var spec = DIALOGS[kind];
        this.dialog = {
          open: true, kind: kind, busy: false, error: '', counts: null, countsState: 'idle',
          opener: event && event.currentTarget ? event.currentTarget : null, from: from || 'case', subject: subject || null
        };
        if (spec.counts) {
          if (spec.fetchCounts || this.current.kind === 'trail') {
            this.loadDialogCounts();
          } else {
            this.dialog.counts = { comments: 0, summit_logs: 0, likes: 0, lists: 0, remote_comments: 0 };
            this.dialog.countsState = 'ready';
          }
        }
        this.focusFirst('dialog-dismiss');
      },

      async loadDialogCounts() {
        var d = this.dialog;
        var run = ++this.countsRun;
        d.countsState = 'loading';
        d.counts = null;
        d.error = '';
        try {
          var spec = this.dialogSpec;
          var counts = spec.fetchCounts ? await spec.fetchCounts(this) :
            await this.api('GET', '/moderation/api/impact?kind=' + encodeURIComponent(this.caseKind) +
              '&iri=' + encodeURIComponent(this.caseIri));
          if (run !== this.countsRun || !d.open) { return; }
          d.counts = counts;
          d.countsState = 'ready';
        } catch (error) {
          if (run !== this.countsRun || !d.open) { return; }
          if (this.endedSession(error)) { this.closeDialog(false); return; }
          d.countsState = 'failed';
        }
      },

      // Closing gives the focus back to what opened the dialog, or to the
      // heading of its section when that button is gone.
      closeDialog(returnFocus) {
        var d = this.dialog;
        if (!d.open) { return; }
        var opener = d.opener;
        this.countsRun++;
        this.dialog = { open: false, kind: '', busy: false, error: '', counts: null, countsState: 'idle', opener: null, from: '', subject: null };
        if (!returnFocus) { return; }
        this.focusSoon(function () {
          if (opener && document.body.contains(opener) && opener.offsetParent !== null) { return opener; }
          return document.getElementById('actions-title') || document.getElementById('suspended-help');
        });
      },

      escapeClose() {
        if (this.dialog.open && !this.dialog.busy) { this.closeDialog(true); }
      },

      backdropClose() {
        if (!this.dialog.busy) { this.closeDialog(true); }
      },

      trapTab(event) {
        var box = document.querySelector('.modal');
        if (!this.dialog.open || !box) { return; }
        var items = Array.prototype.filter.call(box.querySelectorAll('button, a[href], input, select, textarea, [tabindex]'), function (el) {
          return !el.disabled && el.tabIndex >= 0 && el.offsetParent !== null;
        });
        if (items.length === 0) { event.preventDefault(); return; }
        var first = items[0];
        var last = items[items.length - 1];
        var active = document.activeElement;
        if (event.shiftKey && (active === first || !box.contains(active))) {
          event.preventDefault();
          last.focus();
        } else if (!event.shiftKey && (active === last || !box.contains(active))) {
          event.preventDefault();
          first.focus();
        }
      },

      async confirmDialog() {
        var d = this.dialog;
        var spec = this.dialogSpec;
        if (!spec || !this.dialogCanConfirm) { return; }
        var self = this;
        d.busy = true;
        d.error = '';
        var from = d.from;
        var subject = d.subject;
        var after = spec.after && from !== 'case' ? function () { return spec.after(self, subject); } : null;
        var done = await this.runAction(d.kind, function () { return spec.run(self); },
          function (error) { return self.dialogFailed(error, spec); }, after);
        if (done) { return; }
        d.busy = false;
        if (!this.authenticated || this.screen === 'gone') { this.closeDialog(false); return; }
        if (!d.error) { return; }
        this.focusFirst(d.changed ? 'dialog-alert' : 'dialog-confirm');
      },

      // A refusal stays in the dialog, which stays open. The numbers of a remote
      // copy that changed are shown again and wait for a new confirmation.
      async dialogFailed(error, spec) {
        var d = this.dialog;
        d.changed = false;
        var fresh = error.status === 409 && error.code === 'case_changed' && error.body
          ? (spec.changedCounts ? spec.changedCounts(error.body) : error.body.impact) : null;
        if (fresh) {
          d.counts = fresh;
          d.countsState = 'ready';
          d.changed = true;
          d.error = 'The numbers changed while this dialog was open. Check them and confirm again.';
          return true;
        }
        if (error.status === 409 && error.code === 'case_open') {
          this.loadCase(false);
        }
        if (error.status === 0) { d.error = ERROR_NO_ANSWER; }
        else if (error.status >= 500) { d.error = ERROR_SERVER; }
        else { d.error = 'The ' + spec.noun + ' could not be completed. Nothing was changed. Try again.'; }
        return true;
      },

      showNewReports() {
        this.newReports = 0;
        this.result = '';
        this.loadCase(false);
      },

      // ── Toast ──────────────────────────────────────────
      // A result hides itself after a while, but not while the pointer or the
      // focus is on it, and not while it offers new reports to load.
      armToast() {
        var self = this;
        clearTimeout(this.toastTimer);
        this.toastTimer = null;
        if (!this.result || this.toastHeld || this.newReports > 0) { return; }
        this.toastTimer = setTimeout(function () { self.result = ''; }, TOAST_MS);
      },

      holdToast(held) {
        this.toastHeld = held;
        this.armToast();
      },

      dismissToast() {
        var toast = document.getElementById('toast');
        var hadFocus = toast && toast.contains(document.activeElement);
        this.result = '';
        this.newReports = 0;
        this.toastHeld = false;
        if (hadFocus) { this.focusFirst('actions-title', 'suspended-help'); }
      },

      // ── Suspended view ─────────────────────────────────
      entryLine(entry) {
        if (entry.here && entry.origin) {
          return entry.host + ' has also suspended this user and has to lift that itself.';
        }
        return entry.here ? '' : 'Only ' + entry.host + ' can lift this.';
      },
      entryAge(entry) { return entry.here ? 'Suspended ' + this.ageText(entry.suspended_at) : ''; },
      entryKey(entry) { return entry.actor; },
      unsuspendId(entry) { return 'unsuspend-' + entry.actor; },
      unsuspendLabel(entry) { return 'Unsuspend ' + entry.handle; },
      get suspendedEmpty() { return this.suspendedLoaded && !this.loadError && this.suspended.items.length === 0; },

      openUnsuspendRow(entry, event) {
        this.openDialog(entry.is_local ? 'unsuspend_local' : 'unsuspend_remote', event, 'list', this.subjectOfEntry(entry));
      },

      // After a suspension from the list or by handle: the list is read again
      // and the focus goes to the row of the account, or to the help line when
      // that row is on another page.
      async afterSuspended(subject) {
        this.lookupReset();
        this.loadState();
        await this.loadSuspended();
        await this.$nextTick();
        var listed = this.suspended.items.some(function (entry) { return entry.actor === subject.id && entry.here; });
        this.focusFirst(listed ? 'unsuspend-' + subject.id : 'suspended-help');
      },

      // After a lift from the list the focus goes to the button of the next row,
      // else the previous one, else the help line of the card.
      async afterUnsuspended(subject) {
        var items = this.suspended.items;
        var index = -1;
        items.forEach(function (entry, i) { if (entry.actor === subject.id) { index = i; } });
        var next = [];
        var before = [];
        items.forEach(function (entry, i) {
          if (entry.here && entry.actor !== subject.id) { (i > index ? next : before).push(entry.actor); }
        });
        before.reverse();
        this.loadState();
        await this.loadSuspended();
        await this.$nextTick();
        var kept = {};
        this.suspended.items.forEach(function (entry) { if (entry.here) { kept[entry.actor] = true; } });
        var target = next.concat(before).filter(function (actor) { return kept[actor]; })[0];
        this.focusFirst(target ? 'unsuspend-' + target : 'suspended-help');
      },

      // ── Suspend without a report ───────────────────────
      get lookupStatus() { return this.lookup.busy ? 'Looking up user' : ''; },
      get lookupDisabled() { return this.lookup.busy || this.lookupHandle.trim() === ''; },
      get previewKind() { return this.lookup.result.is_local ? 'Local user' : 'Remote user, ' + this.lookup.result.host; },
      get previewReports() {
        return plural(this.lookup.result.open_reports, 'open report', 'open reports') + ' on them and their content';
      },

      lookupEdited() {
        this.lookup.run++;
        this.lookup.result = null;
        this.lookup.error = '';
      },

      lookupReset() {
        this.lookup.run++;
        this.lookup.result = null;
        this.lookup.error = '';
        this.lookupHandle = '';
      },

      dismissLookup() {
        this.lookup.result = null;
        this.focusFirst('lookup-handle');
      },

      // One lookup runs at a time. An answer for a handle that was edited while
      // it was on its way is dropped.
      async findUser() {
        var lookup = this.lookup;
        if (lookup.busy) { return; }
        var handle = this.lookupHandle.trim();
        lookup.result = null;
        lookup.error = '';
        this.result = '';
        if (handle === '') {
          lookup.error = 'Enter a handle.';
          this.focusFirst('lookup-handle');
          return;
        }
        var run = ++lookup.run;
        lookup.busy = true;
        try {
          var found = await this.api('GET', '/moderation/api/lookup?handle=' + encodeURIComponent(handle));
          if (run !== lookup.run) { return; }
          if (found.here) {
            lookup.error = found.handle + ' is already suspended by this server.';
            return;
          }
          lookup.result = found;
          await this.$nextTick();
          this.focusFirst('lookup-suspend');
        } catch (error) {
          if (run !== lookup.run || this.endedSession(error)) { return; }
          lookup.error = has(LOOKUP_ERRORS, error.code) ? LOOKUP_ERRORS[error.code]
            : (error.status === 0 ? LOOKUP_ERROR_NETWORK : LOOKUP_ERROR_SERVER);
          this.focusFirst('lookup-handle');
        } finally {
          lookup.busy = false;
        }
      },

      openSuspendFound(event) {
        var found = this.lookup.result;
        this.openDialog(found.is_local ? 'suspend_local' : 'suspend_remote', event, 'lookup', this.subjectOfEntry(found));
      }
    };
  });
});
