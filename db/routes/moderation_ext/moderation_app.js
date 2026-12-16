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
  var VIEWS = ['open', 'resolved'];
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
  var ERROR_SERVER = 'The server reported an error. Refresh the case to see what changed, then try again.';
  var ERROR_NO_ANSWER = 'No answer from the server. Refresh the case to see whether it went through.';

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
      smtpEnabled: null,
      openTotal: null,

      screen: 'queue',
      view: 'open',
      offset: 0,
      queue: { items: [], total: 0 },
      queueView: '',
      queueLoaded: false,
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
        if (VIEWS.indexOf(parts[0]) >= 0 && parts.length <= 2) {
          var offset = 0;
          if (parts.length === 2) {
            if (!/^\d+$/.test(parts[1])) { return { screen: 'queue', view: 'open', offset: 0, invalid: true }; }
            offset = parseInt(parts[1], 10);
          }
          return { screen: 'queue', view: parts[0], offset: offset };
        }
        return { screen: 'queue', view: 'open', offset: 0, invalid: hash !== '' && hash !== '#' };
      },

      route() {
        if (!this.authenticated) { return; }
        var target = this.parseHash();
        if (target.invalid) { history.replaceState(null, '', '#/open'); }
        var previousScreen = this.screen;
        var previousOffset = this.offset;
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
        this.screen = 'queue';
        this.offset = target.offset;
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
      },

      refresh() {
        this.loadState();
        if (this.screen === 'queue') {
          this.loadQueue();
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

      // Moves focus to the row that was opened, else to the first row, else to
      // the title of the empty state, so focus never drops to the page.
      applyPendingFocus() {
        var wanted = this.pendingFocus;
        this.pendingFocus = '';
        if (!wanted) { return; }
        var self = this;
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
          this.screen = 'case';
          this.liveStatus = 'Case loaded';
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
      get pagerVisible() { return this.queue.total > PAGE_SIZE; },
      get hasNextPage() { return this.offset + PAGE_SIZE < this.queue.total; },
      get pagerText() {
        var last = Math.min(this.offset + this.queue.items.length, this.queue.total);
        return 'Showing ' + (this.offset + 1) + ' to ' + last + ' of ' + this.queue.total;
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
      reporterLine(report) { return report.reporter ? 'by ' + report.reporter.handle : 'by an unknown reporter'; },
      statusLabel(report) { return report.status === 'open' ? 'Open' : this.outcomeLabel(report.action); },

      get resolveSentence() {
        return 'Closes the ' + plural(this.current.open_count, 'open report', 'open reports') + ' on this ' +
          KIND_WORDS[this.current.kind] + '. Nothing is deleted or hidden.';
      },

      get newReportsText() {
        return plural(this.newReports, 'new report', 'new reports') + ' arrived while you were reading and still open.';
      },

      // ── Actions ────────────────────────────────────────
      // Runs one action: all action buttons wait while it runs, a refusal is
      // said in words under the Actions heading, and after a success the case is
      // read again and the focus moves to the result line. fn returns the
      // sentence to show, or throws what api throws.
      async runAction(name, fn) {
        if (this.busy !== '') { return false; }
        this.busy = name;
        this.actionError = '';
        try {
          this.result = await fn();
        } catch (error) {
          if (this.endedSession(error)) { return false; }
          if (error.status === 404) {
            this.current = null;
            this.screen = 'gone';
            return false;
          }
          this.actionError = error.status === 0 ? ERROR_NO_ANSWER : ERROR_SERVER;
          return false;
        } finally {
          this.busy = '';
        }
        await this.loadCase(false);
        this.loadState();
        await this.$nextTick();
        this.focusFirst('case-result');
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

      showNewReports() {
        this.newReports = 0;
        this.loadCase(false);
      }
    };
  });
});
