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
  var FIELD_LABELS = {
    name: 'Name', username: 'Name', description: 'Description', location: 'Location', category: 'Category',
    difficulty: 'Difficulty', tags: 'Tags', distance: 'Distance', elevation_gain: 'Elevation gain',
    elevation_loss: 'Elevation loss', duration: 'Duration', date: 'Date', public: 'Visibility',
    waypoints: 'Waypoints', photos: 'Photos', gpx: 'GPX file', trail_count: 'Trails', avatar: 'Photo',
    text: 'Text', parent: 'On trail', created: 'Posted', handle: 'Handle', summary: 'Bio'
  };
  var VISIBLE_PHOTOS = 6;
  var CLAMP_LINES = 8;
  var TOKEN_RENEW_MARGIN = 15000;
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
      reopenErrors: {},

      clampable: {},
      expanded: {},
      reveal: {},
      imageTries: {},
      imageGone: {},
      photosShown: false,
      fileToken: '',
      tokenTimer: null,

      init() {
        var self = this;
        this.readToken();
        window.addEventListener('hashchange', function () { self.route(); });
        window.addEventListener('resize', function () { self.measureClamps(); });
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
        this.reopenErrors = {};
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

      get originText() {
        var found = this.current;
        if (!found.exists || found.kind === 'actor') { return ''; }
        if (found.is_local) {
          return 'This content is on this server. Deleting it also deletes it on servers that follow its author.';
        }
        return 'This is a copy of content from ' + found.host + '. You can remove the copy here. The original stays on ' + found.host + '.';
      },

      get websiteUrl() { return this.current.exists ? this.safeUrl(this.current.website_url) : ''; },

      // The server only sends http, https or dashboard addresses; anything else is dropped.
      safeUrl(url) { return /^(https?:\/\/|\/_\/)/.test(url || '') ? url : ''; },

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

      reportTime(report) { return this.ageText(report.created) + ' (' + this.fullTime(report.created) + ')'; },
      resolvedAge(report) { return 'Resolved ' + this.ageText(report.resolved_at); },
      commentId(report) { return 'comment-' + report.id; },

      get firstResolved() {
        var reports = this.current.reports;
        for (var i = 0; i < reports.length; i++) {
          if (reports[i].status === 'resolved') { return i; }
        }
        return -1;
      },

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
        var blocks = this.$root.querySelectorAll('[data-clamp]');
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
      // read again and the focus moves to the result line. fn returns the
      // sentence to show, or throws what api throws.
      async runAction(name, fn, onError) {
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
          if (!onError || !(await onError(error))) {
            this.actionError = error.status === 0 ? ERROR_NO_ANSWER : ERROR_SERVER;
          }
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

      reopen(report) {
        var self = this;
        delete this.reopenErrors[report.id];
        return this.runAction('reopen:' + report.id, async function () {
          var done = await self.api('POST', '/moderation/api/report/' + encodeURIComponent(report.id) + '/reopen');
          return done.reopened
            ? 'Report reopened. Nothing that was done to the content was undone.'
            : 'This report was already open. Nothing changed.';
        }, async function (error) {
          self.reopenErrors[report.id] = {
            message: error.status === 409 ? 'Can\'t reopen. The same person already has a newer open report on this item in the same category.'
              : (error.status === 0 ? ERROR_NO_ANSWER : ERROR_SERVER),
            conflict: error.status === 409 ? error.body : null
          };
          if (error.status === 409) {
            await self.loadCase(false);
            await self.$nextTick();
            self.focusFirst(self.reopenId(report));
          }
          return true;
        });
      },

      reopenId(report) { return 'reopen-' + report.id; },
      isReopening(report) { return this.busy === 'reopen:' + report.id; },
      hasReopenError(report) { return !!this.reopenErrors[report.id]; },
      reopenMessage(report) { return this.reopenErrors[report.id] ? this.reopenErrors[report.id].message : ''; },

      // The refusal names the open report that stands in the way: in this case
      // the link goes to it, otherwise to the case that holds it.
      reopenLink(report) {
        var error = this.reopenErrors[report.id];
        if (!error || !error.conflict) { return ''; }
        return this.sameCase(error.conflict) ? 'Go to the open report' : 'Open the case';
      },

      sameCase(conflict) { return conflict.kind === this.caseKind && conflict.iri === this.caseIri; },

      followReopenLink(report) {
        var conflict = this.reopenErrors[report.id].conflict;
        if (!this.sameCase(conflict)) {
          this.openedKey = '';
          window.location.hash = '#/case/open/' + conflict.kind + '/' + encodeURIComponent(conflict.iri);
          return;
        }
        var heading = document.getElementById('report-title-' + conflict.report);
        if (heading) {
          heading.scrollIntoView({ block: 'center' });
          heading.focus();
        }
      },

      get busyText() {
        if (this.busy === 'resolve') { return 'Resolving reports'; }
        return this.busy.indexOf('reopen:') === 0 ? 'Reopening report' : '';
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

      showNewReports() {
        this.newReports = 0;
        this.loadCase(false);
      }
    };
  });
});
