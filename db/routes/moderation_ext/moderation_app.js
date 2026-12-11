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

  Alpine.data('moderationApp', function () {
    return {
      token: null,
      authenticated: false,
      loginState: 'none',
      email: '',
      liveStatus: '',

      screen: 'list',
      view: 'open',
      offset: 0,
      queue: { items: [], total: 0 },
      queueView: '',
      queueLoaded: false,
      openTotal: null,

      loading: false,
      loadError: false,
      sequence: 0,

      caseKey: '',
      caseKind: '',
      caseIri: '',
      current: null,
      caseGone: false,
      result: '',
      newReports: 0,
      actionError: '',
      resolving: false,

      init() {
        var self = this;
        this.readToken();
        window.addEventListener('hashchange', function () { self.route(); });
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
      },

      async apiFetch(path, opts) {
        opts = opts || {};
        var res = await fetch(path, Object.assign({}, opts, {
          headers: Object.assign({ 'Authorization': this.token }, opts.headers || {})
        }));
        if (res.status === 401) { this.endSession('ended'); return null; }
        if (res.status === 403) { this.endSession('forbidden'); return null; }
        return res;
      },

      get loginTitle() { return LOGIN[this.loginState].title; },
      get loginText() { return LOGIN[this.loginState].text; },
      get loginNote() { return LOGIN[this.loginState].note; },

      // The location hash holds the screen, so the back button and a reload work.
      parseHash() {
        var parts = window.location.hash.replace(/^#\//, '').split('/');
        if (parts[0] === 'case' && parts.length >= 4 && has(KIND_WORDS, parts[2])) {
          var iri = '';
          try { iri = decodeURIComponent(parts.slice(3).join('/')); } catch (_) { }
          if (iri) {
            return { screen: 'case', view: parts[1] === 'resolved' ? 'resolved' : 'open', kind: parts[2], iri: iri };
          }
        }
        var offset = parseInt(parts[1], 10);
        return { screen: 'list', view: parts[0] === 'resolved' ? 'resolved' : 'open', offset: offset > 0 ? offset : 0 };
      },

      route() {
        if (!this.authenticated) { return; }
        var target = this.parseHash();
        this.view = target.view;
        if (target.screen === 'case') {
          var key = target.kind + ' ' + target.iri;
          if (this.caseKey !== key) {
            this.current = null;
            this.caseGone = false;
            this.result = '';
            this.newReports = 0;
            this.actionError = '';
          }
          this.caseKey = key;
          this.caseKind = target.kind;
          this.caseIri = target.iri;
          this.screen = 'case';
          this.loadCase(true);
          return;
        }
        this.caseKey = '';
        this.current = null;
        this.screen = 'list';
        this.offset = target.offset;
        this.loadQueue();
      },

      refresh() {
        if (this.screen === 'case') {
          this.result = '';
          this.newReports = 0;
          this.loadCase(false);
        } else {
          this.loadQueue();
        }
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
          var res = await this.apiFetch('/moderation/api/queue?view=' + this.view + '&offset=' + this.offset);
          if (!res || id !== this.sequence) { return; }
          if (!res.ok) { this.loadError = true; this.liveStatus = 'Could not load'; return; }
          var page = await res.json();
          if (id !== this.sequence) { return; }
          this.queue = page;
          this.queueView = this.view;
          this.queueLoaded = true;
          if (this.view === 'open') { this.openTotal = page.total; }
          this.liveStatus = this.pagerVisible ? this.pagerText : plural(page.total, 'case', 'cases') + (this.view === 'open' ? ' open' : ' resolved');
        } catch (_) {
          if (id === this.sequence) { this.loadError = true; this.liveStatus = 'Could not load'; }
        } finally {
          if (id === this.sequence) { this.loading = false; }
        }
      },

      async loadCase(focusTitle) {
        var id = ++this.sequence;
        this.loading = true;
        this.loadError = false;
        try {
          var res = await this.apiFetch('/moderation/api/case?kind=' + encodeURIComponent(this.caseKind) +
            '&iri=' + encodeURIComponent(this.caseIri));
          if (!res || id !== this.sequence) { return; }
          if (res.status === 404) { this.current = null; this.caseGone = true; return; }
          if (!res.ok) { this.loadError = true; this.liveStatus = 'Could not load'; return; }
          var found = await res.json();
          if (id !== this.sequence) { return; }
          this.current = found;
          this.caseGone = false;
          this.liveStatus = 'Case loaded';
          if (focusTitle) {
            await this.$nextTick();
            if (this.$refs.title) { this.$refs.title.focus(); }
          }
        } catch (_) {
          if (id === this.sequence) { this.loadError = true; this.liveStatus = 'Could not load'; }
        } finally {
          if (id === this.sequence) { this.loading = false; }
        }
      },

      showView(view) { window.location.hash = '#/' + view; },

      openCase(row) {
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
      get pagerVisible() { return this.queue.total > PAGE_SIZE; },
      get hasNextPage() { return this.offset + PAGE_SIZE < this.queue.total; },
      get pagerText() {
        var last = Math.min(this.offset + this.queue.items.length, this.queue.total);
        return 'Showing ' + (this.offset + 1) + ' to ' + last + ' of ' + this.queue.total;
      },

      rowKey(row) { return row.kind + ' ' + row.iri; },
      typeLabel(kind) { return has(TYPE_LABELS, kind) ? TYPE_LABELS[kind] : kind; },
      rowTitle(row) { return row.title || 'No name'; },
      byLine(person) { return person ? 'by ' + person.handle : ''; },
      categoryLabel(category) { return has(CATEGORY_LABELS, category) ? CATEGORY_LABELS[category] : category; },

      reportsLine(row) {
        var names = row.categories.map(function (category) { return CATEGORY_LABELS[category] || category; });
        return plural(row.report_count, 'report', 'reports') + ': ' + names.join(', ');
      },

      rowAge(row) {
        return this.view === 'resolved' ? 'Resolved ' + this.ageText(row.resolved_at) : this.ageText(row.oldest);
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
      reporterLine(report) { return report.reporter ? 'by ' + report.reporter.handle : 'by an unknown reporter'; },
      statusLabel(report) { return report.status === 'open' ? 'Open' : 'Resolved'; },

      get resolveSentence() {
        return 'Closes the ' + plural(this.current.open_count, 'open report', 'open reports') + ' on this ' +
          KIND_WORDS[this.current.kind] + '. Nothing is deleted or hidden.';
      },

      get newReportsText() {
        return plural(this.newReports, 'new report', 'new reports') + ' arrived while you were reading and still open.';
      },

      // ── Actions ────────────────────────────────────────
      async resolve() {
        if (this.resolving) { return; }
        this.resolving = true;
        this.actionError = '';
        try {
          var res = await this.apiFetch('/moderation/api/resolve', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ kind: this.caseKind, iri: this.caseIri, seen_until: this.current.seen_until })
          });
          if (!res) { return; }
          if (res.status === 404) { this.current = null; this.caseGone = true; return; }
          if (!res.ok) {
            this.actionError = 'The server reported an error. Refresh the case to see what changed, then try again.';
            return;
          }
          var done = await res.json();
          this.result = done.resolved === 0 && done.still_open === 0
            ? 'These reports were already resolved. Nothing changed.'
            : 'Resolved without action. ' + plural(done.resolved, 'report', 'reports') + ' closed.';
          this.newReports = done.still_open;
          var wasOpen = this.current.open_count > 0;
          await this.loadCase(false);
          if (wasOpen && this.current && this.current.open_count === 0 && this.openTotal !== null && this.openTotal > 0) {
            this.openTotal -= 1;
          }
          await this.$nextTick();
          if (this.$refs.result) { this.$refs.result.focus(); }
        } catch (_) {
          this.actionError = 'No answer from the server. Refresh the case to see whether it went through.';
        } finally {
          this.resolving = false;
        }
      },

      showNewReports() {
        this.newReports = 0;
        this.loadCase(false);
      }
    };
  });
});
