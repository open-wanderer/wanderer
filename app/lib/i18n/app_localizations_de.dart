// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for German (`de`).
class AppLocalizationsDe extends AppLocalizations {
  AppLocalizationsDe([String locale = 'de']) : super(locale);

  @override
  String get about => 'Über';

  @override
  String get about_changelog => 'What\'s new';

  @override
  String get about_discord_subtitle => 'Chat with the community';

  @override
  String get about_github_subtitle => 'Source code, issues and contributions';

  @override
  String get about_license => 'License';

  @override
  String get about_licenses => 'Open source licenses';

  @override
  String get about_privacy_policy => 'Privacy policy';

  @override
  String get about_report_bug => 'Report a bug';

  @override
  String about_version(String version) {
    return 'Version $version';
  }

  @override
  String get appearance => 'Darstellung';

  @override
  String get account => 'Konto';

  @override
  String get account_delete_confirm =>
      'Du bist dabei, dein Konto zu löschen. Alle deine Routen werden ebenfalls gelöscht. Möchtest du fortfahren?';

  @override
  String get account_privacy => 'Privatsphäre des Kontos';

  @override
  String get add_bio => 'Bio hinzufügen';

  @override
  String get bio_saved_successfully => 'Bio gespeichert';

  @override
  String get add_waypoint => 'Wegpunkt hinzufügen';

  @override
  String get after => 'Nach';

  @override
  String get all => 'Alle';

  @override
  String get altitude => 'Höhe';

  @override
  String get author => 'Autor';

  @override
  String get average_speed => 'Durchschn. Geschwindigkeit';

  @override
  String get background_location_body =>
      'wanderer erfasst Standortdaten im Hintergrund, damit deine Tour weiter aufgezeichnet wird, wenn der Bildschirm aus ist oder du die App schließt. Deine Aufzeichnung bleibt auf deinem Gerät, bis du die Tour speicherst.\n\nAndroid bietet das nur in den Systemeinstellungen an: Öffne „Berechtigungen“ → „Standort“ und wähle „Immer zulassen“.';

  @override
  String get background_location_confirm => 'Einstellungen öffnen';

  @override
  String get background_location_title =>
      'Aufzeichnung im Hintergrund fortsetzen';

  @override
  String get basic_info => 'Basisinformation';

  @override
  String get before => 'Vor';

  @override
  String get by => 'von';

  @override
  String get cancel => 'Abbrechen';

  @override
  String get discard => 'Verwerfen';

  @override
  String get discard_trail_confirm =>
      'Diese Route und ihre Änderungen verwerfen?';

  @override
  String get discard_trail_changes_confirm =>
      'Deine Änderungen an dieser Route verwerfen?';

  @override
  String get discard_draft_changes_confirm =>
      'Deine Änderungen verwerfen? Die Aufnahme bleibt als Entwurf in deiner Bibliothek.';

  @override
  String card(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Karten',
      one: 'Karte',
    );
    return '$_temp0';
  }

  @override
  String get categories => 'Kategorien';

  @override
  String get category => 'Kategorie';

  @override
  String get change_email => 'Email ändern';

  @override
  String get change_password => 'Passwort ändern';

  @override
  String get clear_all => 'Alle ausblenden';

  @override
  String get close => 'Schließen';

  @override
  String comment(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Kommentare',
      one: 'Kommentar',
    );
    return '$_temp0';
  }

  @override
  String get completed => 'Abgeschlossen';

  @override
  String get completion_status => 'Abschlussstatus';

  @override
  String get confirm_deletion => 'Löschen bestätigen';

  @override
  String get couldnt_start_navigation =>
      'Navigation konnte nicht gestartet werden. Prüfe deine Verbindung und versuche es erneut.';

  @override
  String get location_services_disabled =>
      'Ortungsdienste sind deaktiviert. Bitte aktiviere GPS, um die Navigation zu nutzen.';

  @override
  String get location_permission_denied =>
      'Für die Navigation wird eine Standortberechtigung benötigt.';

  @override
  String get location_permission_permanently_denied =>
      'Die Standortberechtigung wurde dauerhaft verweigert. Bitte aktiviere sie in den Einstellungen.';

  @override
  String get location_unavailable =>
      'Standort konnte nicht ermittelt werden. Bitte versuchen Sie es erneut.';

  @override
  String get copy_link => 'Link kopieren';

  @override
  String get create_waypoint => 'Wegpunkt erstellen';

  @override
  String get creation_date => 'Erstellungsdatum';

  @override
  String get current_password => 'Aktuelles Passwort';

  @override
  String get danger_zone => 'Gefahrenzone';

  @override
  String get date => 'Datum';

  @override
  String get delete => 'Löschen';

  @override
  String get not_now => 'Jetzt nicht';

  @override
  String get open => 'Öffnen';

  @override
  String get delete_account => 'Konto löschen';

  @override
  String get delete_trail_confirm =>
      'Möchtest Du diese Route wirklich löschen? Diese Aktion kann nicht rückgängig gemacht werden.';

  @override
  String get delete_blocked_while_uploading =>
      'Diese Route wird gerade hochgeladen. Warten Sie, bis der Upload beendet ist, und versuchen Sie es erneut.';

  @override
  String get delete_unsynced_trail_confirm =>
      'Diese Route löschen? Sie wurde noch nicht hochgeladen und kann daher nicht rückgängig gemacht werden.';

  @override
  String get delete_needs_connection =>
      'Diese Route ist bereits auf dem Server. Verbinden Sie sich mit dem Internet, um sie zu löschen.';

  @override
  String get description => 'Beschreibung';

  @override
  String get difficult => 'Schwer';

  @override
  String get difficulty => 'Schwierigkeit';

  @override
  String get directions => 'Wegbeschreibung';

  @override
  String get distance => 'Distanz';

  @override
  String get download => 'Herunterladen';

  @override
  String get duration => 'Dauer';

  @override
  String get easy => 'Einfach';

  @override
  String get edit => 'Bearbeiten';

  @override
  String get edit_needs_connection =>
      'Bearbeiten funktioniert auf der Server-Kopie dieser Route. Verbinde dich mit dem Internet, um sie zu bearbeiten.';

  @override
  String get edit_waypoint => 'Wegpunkt bearbeiten';

  @override
  String get edited => 'bearbeitet';

  @override
  String get elevation_gain => 'Höhenunterschied (aufw.)';

  @override
  String get elevation_loss => 'Höhenunterschied (abw.)';

  @override
  String get elevation_no_terrain_data =>
      'Für diese Strecke gibt es keine verwendbaren Geländedaten. Es wurde nichts geändert.';

  @override
  String get elevation_profile => 'Höhenprofil';

  @override
  String get elevation_update_failed =>
      'Die Höhe konnte nicht aktualisiert werden. Es wurde nichts geändert.';

  @override
  String get elevation_updated => 'Höhe aktualisiert';

  @override
  String get email => 'E-Mail';

  @override
  String get email_not_unique => 'Diese E-Mail-Adresse wird bereits verwendet.';

  @override
  String get email_updated => 'E-Mail aktualisiert';

  @override
  String get error_deleting_trail => 'Fehler beim Löschen der Route';

  @override
  String get error_reading_file => 'Fehler beim Lesen der Datei';

  @override
  String get error_saving_settings => 'Fehler beim Speichern der Einstellungen';

  @override
  String get error_saving_trail => 'Fehler beim Speichern der Route';

  @override
  String get error_updating_password =>
      'Fehler beim Aktualisieren des Passworts';

  @override
  String get explore => 'Erkunden';

  @override
  String get exit_navigation => 'Beenden';

  @override
  String get stop_navigation_confirm =>
      'Navigation beenden und zur Route zurückkehren?';

  @override
  String get stop_recording => 'Aufnahme stoppen';

  @override
  String get stop_recording_confirm => 'Aufnahme stoppen?';

  @override
  String get search_this_area => 'In diesem Bereich suchen';

  @override
  String get filter_category_deselect_hint =>
      'Press and hold to deselect a category';

  @override
  String get filter_tags => 'Tags filtern';

  @override
  String get filter_trails => 'Routen filtern';

  @override
  String get finish => 'Ziel';

  @override
  String get finish_disabled_hint =>
      'Fügen Sie mindestens 2 Ankerpunkte hinzu, um Ihre Route abzuschließen.';

  @override
  String get follow => 'Folgen';

  @override
  String get followers => 'Follower';

  @override
  String get following => 'Folgt';

  @override
  String get from_photos => 'Aus Fotos';

  @override
  String get gpx_error_malformed => 'The GPX file could not be read.';

  @override
  String get gpx_error_too_complex =>
      'The GPX track is too complex to process.';

  @override
  String get gpx_error_too_large => 'The GPX file is too large.';

  @override
  String get gpx_error_truncated =>
      'The GPX file is incomplete. Export it again and try once more.';

  @override
  String get help => 'Hilfe';

  @override
  String get hiking => 'Wandern';

  @override
  String get home => 'Zuhause';

  @override
  String get icon => 'Icon';

  @override
  String get imperial => 'Imperial';

  @override
  String get joined => 'Beigetreten';

  @override
  String get language => 'Sprache';

  @override
  String get latitude => 'Breitengrad';

  @override
  String get like_status => '\"Gefällt mir\" Status';

  @override
  String get liked => 'Gefällt mir';

  @override
  String get likes => 'Likes';

  @override
  String list(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Listen',
      one: 'Liste',
    );
    return '$_temp0';
  }

  @override
  String get location => 'Standort';

  @override
  String get locations => 'Orte';

  @override
  String get center_on_my_location => 'Auf meinen Standort zentrieren';

  @override
  String get location_tracking_notification_title => 'wanderer';

  @override
  String get location_tracking_notification_text => 'Route wird aufgezeichnet';

  @override
  String location_tracking_notification_text_navigating(String trail) {
    return 'Navigation: $trail';
  }

  @override
  String get forgot_password => 'Passwort vergessen?';

  @override
  String get forgot_password_text =>
      'Wir senden dir einen Link an deine E-Mail-Adresse, mit dem du ein neues Passwort festlegen kannst.';

  @override
  String get forgot_password_send => 'Link senden';

  @override
  String get forgot_password_error =>
      'Die E-Mail konnte nicht angefordert werden. Prüfe deine Verbindung und versuche es erneut.';

  @override
  String get forgot_password_sent_title => 'Schau in dein Postfach';

  @override
  String forgot_password_sent_text(String email, String server) {
    return 'Falls es auf $server ein Konto für $email gibt, erhältst du in Kürze eine E-Mail. Öffne den Link darin, um ein neues Passwort festzulegen, und melde dich dann hier an.';
  }

  @override
  String get forgot_password_sent_hint =>
      'Nichts angekommen? Sieh im Spam-Ordner nach. Falls die E-Mail auch dort nicht ist, wende dich an die Administration deines Servers.';

  @override
  String get forgot_password_other_address => 'Andere Adresse verwenden';

  @override
  String get back_to_login => 'Zurück zum Login';

  @override
  String get login => 'Login';

  @override
  String get logout => 'Logout';

  @override
  String get longitude => 'Längengrad';

  @override
  String get map => 'Karte';

  @override
  String get metric => 'Metrisch';

  @override
  String get moderate => 'Mittel';

  @override
  String get my_account => 'Mein Konto';

  @override
  String in_distance(String distance) {
    return 'in $distance';
  }

  @override
  String get name => 'Name';

  @override
  String get navigate => 'Navigieren';

  @override
  String get new_password => 'Neues Passwort';

  @override
  String get new_password_success => 'Neues Passwort wurde gesetzt';

  @override
  String get new_trail => 'Neue Route';

  @override
  String get trail_source_planner => 'Routen-Planer öffnen';

  @override
  String get trail_source_planner_description =>
      'Zeichne eine neue Route auf der Karte, Wegpunkt für Wegpunkt.';

  @override
  String get trail_source_record => 'Route aufzeichnen';

  @override
  String get trail_source_record_description =>
      'Verfolge deine Position live und zeichne deine Tour in Echtzeit auf.';

  @override
  String get trail_source_import => 'Datei importieren';

  @override
  String get trail_source_import_description =>
      'Lade GPX-, KML-, KMZ-, TCX- oder FIT-Dateien direkt von deinem Gerät hoch.';

  @override
  String get trail_source_import_error =>
      'Datei konnte nicht importiert werden';

  @override
  String get trail_source_offline_import_error =>
      'Offline können nur GPX-Dateien importiert werden';

  @override
  String get no_comments_so_far => 'Bisher keine Kommentare';

  @override
  String get no_data => 'Keine Daten';

  @override
  String get no_description_for_now => 'Noch keine Beschreibung';

  @override
  String get no_difficulty => 'Not specified';

  @override
  String get no_gps_data_in_image => 'Keine GPS Daten im Bild';

  @override
  String get no_preference => 'Keine Präferenz';

  @override
  String get no_trails_found => 'Keine Routen gefunden';

  @override
  String get not_completed => 'Nicht abgeschlossen';

  @override
  String get notifications => 'Benachrichtigungen';

  @override
  String get only_me => 'Nur ich';

  @override
  String get or => 'oder';

  @override
  String get own_trails_empty_body =>
      'Routen, die du offline aufnimmst oder speicherst, erscheinen hier und werden automatisch hochgeladen, sobald du wieder online bist.';

  @override
  String get own_trails_empty_title => 'Noch nichts gespeichert';

  @override
  String get own_trails_offline_banner =>
      'Offline — zeigt nur Routen auf diesem Gerät an.';

  @override
  String get trails_on_device => 'Routen (auf Gerät)';

  @override
  String get pause => 'Pausieren';

  @override
  String get password => 'Passwort';

  @override
  String get password_confirm => 'Passwort bestätigen';

  @override
  String get passwords_must_match => 'Passwörter müssen übereinstimmen';

  @override
  String photo_copy_failed_toast(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Route gespeichert, aber $count Fotos konnten nicht gespeichert werden.',
      one: 'Route gespeichert, aber 1 Foto konnte nicht gespeichert werden.',
    );
    return '$_temp0';
  }

  @override
  String get photos => 'Fotos';

  @override
  String photos_skipped_no_gps(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count Fotos übersprungen — keine GPS-Daten',
      one: '1 Foto übersprungen — keine GPS-Daten',
    );
    return '$_temp0';
  }

  @override
  String get privacy => 'Privatsphäre';

  @override
  String get private => 'Privat';

  @override
  String get profile => 'Profil';

  @override
  String get public => 'Öffentlich';

  @override
  String get reached_end_of_trail => 'Du hast das Ende des Wegs erreicht.';

  @override
  String get register => 'Registrieren';

  @override
  String get reorder_photos_hint =>
      'Lange drücken und ziehen, um Fotos neu zu ordnen.';

  @override
  String get reset => 'Zurücksetzen';

  @override
  String get resume => 'Fortsetzen';

  @override
  String resume_navigation_prompt(String trail) {
    return 'Navigation von $trail fortsetzen?';
  }

  @override
  String get resume_recording_prompt => 'Aufnahme fortsetzen?';

  @override
  String route(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Routen',
      one: 'Route',
    );
    return '$_temp0';
  }

  @override
  String get follow_roads => 'Straßen folgen';

  @override
  String get follow_roads_description =>
      'Passen Sie die aufgezeichnete Route an die nächstgelegenen Straßen und Wege an.';

  @override
  String get follow_roads_saved_description =>
      'Richtet den gespeicherten Track an den nächsten Straßen und Wegen aus. Die Höhendaten werden durch Werte aus der Karte ersetzt.';

  @override
  String get recalculate_heights => 'Höhen neu berechnen';

  @override
  String get recalculate_heights_description =>
      'Ersetzen Sie die aufgezeichnete GPS-Höhe durch genauere Werte aus Kartendaten.';

  @override
  String get recalculate_heights_on_upload =>
      'Der Server ersetzt die Höhendaten durch Werte aus der Karte, sobald die Route hochgeladen ist.';

  @override
  String get recalculate_heights_follow_roads =>
      'Bei „Straßen folgen“ immer an: Ausgerichtete Punkte haben keine eigenen Höhendaten.';

  @override
  String get trail_saved_elevation_failed =>
      'Route gespeichert, aber die Höhendaten konnten nicht aktualisiert werden.';

  @override
  String get track_transform_failed =>
      'Couldn\'t adjust the track. Check your connection and try again.';

  @override
  String get save => 'Speichern';

  @override
  String get save_track => 'Pfad speichern';

  @override
  String get search => 'Suche';

  @override
  String get search_for_trails_places => 'Suche nach Routen, Listen, Orten';

  @override
  String get select_date => 'Datum auswählen';

  @override
  String get settings => 'Einstellungen';

  @override
  String get settings_notification_comment_mention =>
      'Jemand hat dich in einem Kommentar erwähnt';

  @override
  String get settings_notification_list_share =>
      'Jemand hat eine Liste mit Dir geteilt';

  @override
  String get settings_notification_new_follower =>
      'Du hast einen neuen Follower';

  @override
  String get settings_notification_summit_log_create =>
      'Jemand hat einen Gipfelbuch_Eintrag zu deiner Route erstellt';

  @override
  String get settings_notification_summit_log_mention =>
      'Jemand hat dich in einem Gipfelbuch Eintrag erwähnt';

  @override
  String get settings_notification_trail_comment =>
      'Jemand hat einen Kommentar zu Deiner Route hinterlassen';

  @override
  String get settings_notification_trail_like =>
      'Jemand hat deiner Route ein \"Gefällt mir\" gegeben';

  @override
  String get settings_notification_trail_mention =>
      'Jemand hat dich in einer Route erwähnt';

  @override
  String get settings_notification_trail_share =>
      'Jemand hat eine Route mit Dir geteilt';

  @override
  String get settings_privacy_account_private =>
      'Nur Du kannst dein Profil sehen. Du wirst nicht in den Suchergebnissen angezeigt. Andere Benutzer können Dir nicht folgen oder Routen mit Dir teilen. Du kannst weiterhin Routen oder Listen veröffentlichen.';

  @override
  String get settings_privacy_account_public =>
      'Jeder kann Dein Profil sehen. Du erscheinst in den Suchergebnissen. Andere Benutzer können Dir folgen und Routen mit Dir teilen.';

  @override
  String get settings_privacy_lists_private =>
      'Deine Listen sind standardmäßig privat. Niemand außer Dir kann sie sehen. Du kannst diese Einstellung jederzeit für einzelne Listen ändern.';

  @override
  String get settings_privacy_lists_public =>
      'Deine Listen sind standardmäßig öffentlich. Jeder kann sie sehen. Du kannst diese Einstellung jederzeit für einzelne Listen ändern.';

  @override
  String get settings_privacy_trails_private =>
      'Deine Routen sind standardmäßig privat. Niemand außer Dir kann sie sehen. Du kannst diese Einstellung jederzeit für einzelne Routen ändern.';

  @override
  String get settings_privacy_trails_public =>
      'Deine Trails sind standardmäßig öffentlich. Jeder kann sie sehen. Du kannst diese Einstellung jederzeit für einzelne Routen ändern.';

  @override
  String get share => 'Teilen';

  @override
  String get share_profile => 'Profil teilen';

  @override
  String get shared => 'Geteilt';

  @override
  String get shortcut_new_trail => 'New trail';

  @override
  String get show_on_map => 'Auf der Karte anzeigen';

  @override
  String signout_unsynced_warning(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Du hast $count Routen noch nicht hochgeladen. Abmelden löscht sie nicht — sie sind immer noch hier, wenn du wiederkommst — aber sie werden bis dahin nicht hochgeladen.',
      one: 'Du hast 1 Route noch nicht hochgeladen. Abmelden löscht sie nicht – sie ist immer noch hier, wenn du wiederkommst –, aber sie wird bis dahin nicht hochgeladen.',
    );
    return '$_temp0';
  }

  @override
  String get slogan => 'Deine Routen. Deine Daten. Dein Server.';

  @override
  String get sort => 'Sortieren';

  @override
  String get speed => 'Geschwindigkeit';

  @override
  String get start => 'Start';

  @override
  String get subcategories => 'Unterkategorien';

  @override
  String get summit_book => 'Gipfelbuch';

  @override
  String get sync_discard_draft_confirm =>
      'Diese Aufnahme löschen? Sie wurde nirgends hochgeladen.';

  @override
  String get sync_draft => 'Entwurf';

  @override
  String get sync_failed => 'Upload fehlgeschlagen · Zum Wiederholen tippen';

  @override
  String get sync_pending => 'Warten auf Upload';

  @override
  String get sync_section_failed_body =>
      'Der Upload hat nicht geklappt. Versuche es erneut.';

  @override
  String get sync_section_pending_online_body =>
      'Wird gleich automatisch hochgeladen.';

  @override
  String get sync_section_uploading_body =>
      'Diese Route wird an deinen Server gesendet.';

  @override
  String get sync_section_draft_body =>
      'Diese Aufnahme ist nur auf diesem Gerät gespeichert.';

  @override
  String get sync_section_draft_title => 'Noch nicht hochgeladen';

  @override
  String get sync_section_failed_title => 'Upload fehlgeschlagen';

  @override
  String get sync_section_pending_offline_body =>
      'Wird hochgeladen, sobald du wieder online bist';

  @override
  String get sync_section_retry => 'Erneut versuchen';

  @override
  String get sync_section_upload => 'Hochladen';

  @override
  String get sync_section_upload_now => 'Jetzt hochladen';

  @override
  String get sync_uploading => 'Wird hochgeladen…';

  @override
  String get tags => 'Tags';

  @override
  String get theme_dark => 'Dunkel';

  @override
  String get theme_light => 'Hell';

  @override
  String get theme_system => 'System folgen';

  @override
  String get time_in_motion => 'Zeit in Bewegung';

  @override
  String trail(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Routen',
      one: 'Route',
    );
    return '$_temp0';
  }

  @override
  String get trail_saved_successfully => 'Route gespeichert';

  @override
  String get trail_not_on_this_device =>
      'Dieser Route ist nicht mehr auf diesem Gerät.';

  @override
  String get trail_uploaded_reopen_to_edit =>
      'Diese Route wurde hochgeladen. Öffne sie erneut von deinen Routen, um sie weiter zu bearbeiten.';

  @override
  String get some_waypoints_failed_to_save =>
      'Route gespeichert, aber einige Wegpunkte konnten nicht gespeichert werden';

  @override
  String get units => 'Einheiten';

  @override
  String get update_elevation_with_terrain_data =>
      'Höhe mit Geländedaten aktualisieren';

  @override
  String get users => 'Benutzer';

  @override
  String get username => 'Nutzername';

  @override
  String get username_not_unique =>
      'Dieser Nutzername ist bereits vergeben. Bitte versuche es mit einem anderen.';

  @override
  String get visibilty_status => 'Sichtbarkeit';

  @override
  String get web => 'App und Web';

  @override
  String waypoints(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Wegpunkte',
      one: 'Wegpunkt',
    );
    return '$_temp0';
  }

  @override
  String get welcome_to => 'Willkommen bei';

  @override
  String get wrong_username_or_password =>
      'Falscher Nutzername oder falsches Passwort';

  @override
  String get oauth_provider_unavailable =>
      'This server no longer offers this sign-in option.';

  @override
  String get oauth_login_rate_limited =>
      'Too many sign-in attempts from your network. Try again in a minute.';

  @override
  String oauth_login_rate_limited_seconds(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: '$seconds seconds',
      one: '1 second',
    );
    return 'Too many sign-in attempts from your network. Try again in $_temp0.';
  }

  @override
  String get oauth_login_server_unavailable =>
      'The server is temporarily unavailable. Try signing in again later.';

  @override
  String get oauth_login_rejected =>
      'The server could not start this sign-in. Try again, and update the app if it keeps failing.';

  @override
  String get server_incompatible_title => 'Server nicht unterstützt';

  @override
  String get server_incompatible =>
      'Auf diesem Server läuft eine wanderer-Version, die die App nicht unterstützt. Anmelden ist möglich, sobald er aktualisiert wurde.';

  @override
  String server_incompatible_version(String version) {
    return 'Serverversion: $version';
  }

  @override
  String get server_incompatible_docs => 'Server aktualisieren';

  @override
  String get you_have_arrived => 'Angekommen';

  @override
  String get settings_categories_confirm_disable_title =>
      'Diese Kategorie trotzdem ausblenden?';

  @override
  String get settings_categories_confirm_disable_subcategory_title =>
      'Diese Unterkategorie trotzdem ausblenden?';

  @override
  String settings_categories_confirm_disable_body(int count) {
    return '$count Ihrer Trails verwenden diese Kategorie. Sie bleiben veröffentlicht, aber dieser Filter wird nicht angezeigt.';
  }

  @override
  String get settings_categories_confirm_view_trails => 'Routen anzeigen';

  @override
  String get settings_categories_confirm_disable_confirm =>
      'Trotzdem deaktivieren';

  @override
  String get settings_categories_empty_title => 'Keine Unter-Kategorien';

  @override
  String get settings_categories_empty_body =>
      'Diese Kategorie hat keine zu konfigurierenden Unterkategorien.';

  @override
  String get settings_categories_reorder_hint =>
      'Kategorien bestimmen, welche Routentypen Sie sehen und in welcher Reihenfolge. Schalten Sie eine aus, um sie in Filtern zu verstecken — Ihre Routen bleiben veröffentlicht, sie erscheinen einfach nicht unter dieser Kategorie. Tippen Sie auf eine Kategorie, um ihre Unterkategorien individuell zu verwalten.\n\nUm die Reihenfolge zu ändern, drücken und halten Sie eine Zeile und ziehen Sie sie dann an eine neue Position. Die Reihenfolge, die Sie hier einstellen, wird überall verwendet, wo Kategorien angezeigt werden.';

  @override
  String get something_went_wrong => 'Etwas ist schief gelaufen';

  @override
  String get technical_details => 'Technische Details';

  @override
  String get link => 'Verknüpfen';

  @override
  String get url => 'URL';

  @override
  String get open_in_new_tab => 'In neuem Tab öffnen';

  @override
  String get remove => 'Entfernen';

  @override
  String get remove_download_confirm_body =>
      'Dies entfernt die heruntergeladene Kopie von diesem Gerät. Die Route selbst wird nicht gelöscht — Sie müssen sie erneut herunterladen, um sie offline nutzen zu können.';

  @override
  String get apply => 'Anwenden';

  @override
  String get add_at_least_2_anchors_hint =>
      'Fügen Sie mindestens 2 Ankerpunkte hinzu, um das Höhenprofil zu sehen.';

  @override
  String get reverse_direction => 'Richtung umkehren';

  @override
  String get delete_all => 'Alle löschen';

  @override
  String get auto_routing => 'Auto-Routing aktivieren';

  @override
  String get auto_routing_hint =>
      'Automatisch den Straßen und Pfaden zwischen den Ankerpunkten folgen.';

  @override
  String get travel_profile => 'Fortbewegungsmittel';

  @override
  String get no_elevation_data => 'No elevation data';

  @override
  String get available_offline => 'Offline verfügbar';

  @override
  String get no_lists_found => 'Keine Listen gefunden';

  @override
  String get search_lists => 'Liste suchen…';

  @override
  String get search_for_a_location => 'Nach einem Ort suchen';

  @override
  String no_results_for_query(String query) {
    return 'Keine Ergebnisse für „$query“';
  }

  @override
  String get filter => 'Filter';

  @override
  String get no_bio_yet => 'Noch keine Biografie.';

  @override
  String get show_more => 'Mehr anzeigen';

  @override
  String get show_less => 'Weniger anzeigen';

  @override
  String get timeline => 'Timeline';

  @override
  String get today => 'Heute';

  @override
  String get yesterday => 'Gestern';

  @override
  String get timeline_shared_trail => 'hat eine Route geteilt';

  @override
  String get timeline_created_list => 'hat eine Liste erstellt';

  @override
  String get timeline_logged_summit => 'hat einen Gipfel eingetragen';

  @override
  String timeline_list_more(int count) {
    return '$count weitere';
  }

  @override
  String get timeline_end => 'Du bist auf dem neuesten Stand.';

  @override
  String get timeline_load_more_failed =>
      'Weitere Beiträge konnten nicht geladen werden.';

  @override
  String get profile_about => 'Über';

  @override
  String get profile_feed_empty_own => 'Du hast noch keine Aktivitäten.';

  @override
  String profile_feed_empty_other(String username) {
    return '$username hat noch keine Aktivitäten.';
  }

  @override
  String get find_people => 'Find people';

  @override
  String get profile_trails_empty_other_title => 'No public trails yet';

  @override
  String profile_trails_empty_other_body(String username) {
    return 'Trails $username makes public will appear here.';
  }

  @override
  String get profile_lists_empty_own_title => 'No lists yet';

  @override
  String get profile_lists_empty_own_body =>
      'Lists group trails into collections, like a multi-day trek or your local favorites. Tap the plus button to create one.';

  @override
  String get profile_lists_empty_other_title => 'No public lists yet';

  @override
  String profile_lists_empty_other_body(String username) {
    return 'Lists $username makes public will appear here.';
  }

  @override
  String get profile_following_empty_title => 'Not following anyone yet';

  @override
  String get profile_following_empty_own_body =>
      'Follow people to stay up to date with their newest public trails, including people on other instances.';

  @override
  String profile_following_empty_other_body(String username) {
    return 'Accounts $username follows will appear here.';
  }

  @override
  String get profile_followers_empty_title => 'No followers yet';

  @override
  String get profile_followers_empty_own_body =>
      'People who follow you will appear here and stay up to date with your newest public trails.';

  @override
  String profile_followers_empty_other_body(String username) {
    return 'People who follow $username will appear here.';
  }

  @override
  String get library_empty_title => 'Keine heruntergeladenen Routen';

  @override
  String get library_empty_body =>
      'Routen, die du herunterlädst, werden hier gespeichert, damit du sie offline öffnen kannst.';

  @override
  String get library_empty_search_body =>
      'Versuche einen anderen Suchbegriff oder setze die Filter zurück.';

  @override
  String get search_location => 'Ort suchen';

  @override
  String no_servers_match_query(String query) {
    return 'Keine Server stimmen überein mit \"$query\"';
  }

  @override
  String get use_custom_url_instead => 'Eigene URL verwenden';

  @override
  String get reset_elevation_data => 'Höhendaten zurücksetzen';

  @override
  String get select_instance => 'Instanz auswählen';

  @override
  String get enter_server_url_hint => 'Server-URL eingeben (z.B. wanderer.to)';

  @override
  String get last_used => 'Zuletzt verwendet';

  @override
  String get community_instances => 'Community-Instanzen';

  @override
  String get server_for_everyone => 'For everyone';

  @override
  String server_for_countries(String countries) {
    return 'For $countries';
  }

  @override
  String server_mostly(String activities) {
    return 'Mostly $activities';
  }

  @override
  String get server_signup_closed => 'Signup closed';

  @override
  String get server_offline => 'Offline';

  @override
  String get server_demo => 'For testing. Data is reset regularly.';

  @override
  String server_public_trails(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString public trails',
      one: '1 public trail',
    );
    return '$_temp0';
  }

  @override
  String server_users(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString users',
      one: '1 user',
    );
    return '$_temp0';
  }

  @override
  String get add_your_server => 'Add your server';

  @override
  String get search_library => 'Bibliothek durchsuchen…';

  @override
  String language_and_units(String language, String units) {
    return '$language & $units';
  }

  @override
  String get edit_route => 'Route bearbeiten';

  @override
  String get undo => 'Rückgängig';

  @override
  String get redo => 'Wiederholen';

  @override
  String get bold => 'Fett';

  @override
  String get italic => 'Kursiv';

  @override
  String get underline => 'Unterstrichen';

  @override
  String get bullet_list => 'Aufzählung';

  @override
  String get mention_someone => 'Jemanden erwähnen';

  @override
  String get ordered_list => 'Geordnete Liste';

  @override
  String get blockquote => 'Zitat';

  @override
  String library_drafts(int n) {
    return 'Entwürfe ($n)';
  }

  @override
  String get library_empty_drafts_search_body =>
      'Versuche einen anderen Suchbegriff.';

  @override
  String get library_downloads => 'Heruntergeladen';

  @override
  String get library => 'Bibliothek';

  @override
  String get settings_offline_regions_title => 'Offline-Karten / Regionen';

  @override
  String get regions_search_hint => 'Nach Region suchen';

  @override
  String get regions_dem_toggle_label => 'Höhendaten herunterladen (DEM)';

  @override
  String get regions_dem_toggle_caption =>
      'Fügt Hangschattierung hinzu; vergrößert die Downloadgröße';

  @override
  String get regions_update_available => 'Update verfügbar';

  @override
  String get regions_update_action => 'Aktualisieren';

  @override
  String get regions_retry => 'Erneut versuchen';

  @override
  String get regions_not_yet_available => 'Noch nicht verfügbar';

  @override
  String get regions_build_failed => 'Build fehlgeschlagen';

  @override
  String regions_delete_confirm_title(String name) {
    return '$name löschen?';
  }

  @override
  String get regions_delete_confirm_body =>
      'Dies entfernt die heruntergeladene Karte und die Höhendaten für diese Region. Sie müssen sie erneut herunterladen, um sie offline zu nutzen.';

  @override
  String get regions_delete_confirm_action => 'Löschen';

  @override
  String regions_disk_usage_summary(String size, num count) {
    return '$size in $count heruntergeladenen Region(en)';
  }

  @override
  String get regions_empty_search_title => 'Keine passenden Regionen';

  @override
  String get regions_empty_search_body =>
      'Versuchen Sie es mit einem anderen Suchbegriff.';

  @override
  String get regions_empty_catalog_title => 'Keine Offline-Regionen verfügbar';

  @override
  String get regions_empty_catalog_body =>
      'Fragen Sie den Administrator Ihrer wanderer Instanz, die herunterladbaren Regionen zu konfigurieren.';

  @override
  String get regions_vector_tile_title => 'Vektor';

  @override
  String get regions_dem_tile_title => 'Höhendaten';

  @override
  String get regions_download_failed => 'Download fehlgeschlagen';

  @override
  String get regions_dem_locked_subtitle => 'Zuerst Kartendaten herunterladen';

  @override
  String get regions_offline_unavailable_title =>
      'Regionen können nicht geladen werden';

  @override
  String get regions_offline_unavailable_body =>
      'Verbinden Sie sich mit dem Internet, um herunterladbare Regionen zu durchsuchen und zu verwalten.';

  @override
  String get regions_map_geometry_failed =>
      'Konnte die Regionsumrandung nicht laden';

  @override
  String get regions_map_back_label => 'Zurück zu den Regionen';

  @override
  String regions_group_expand_label(String name) {
    return '$name ausklappen';
  }

  @override
  String regions_group_collapse_label(String name) {
    return '$name einklappen';
  }

  @override
  String get offline_title => 'Sie sind Offline';

  @override
  String get offline_try_again => 'Erneut versuchen';

  @override
  String get offline_map_body =>
      'Verbinde dich mit dem Internet, um die Karte zu laden. Heruntergeladene Routen sind verfügbar.';

  @override
  String get offline_list_body =>
      'Verbinden Sie sich mit dem Internet, um Listen zu laden.';

  @override
  String get offline_profile_body =>
      'Verbinden Sie sich mit dem Internet, um Ihr vollständiges Profil zu laden.';

  @override
  String get offline_settings_banner =>
      'Sie sind offline. Einstellungen sind schreibgeschützt, bis Sie sich wieder verbinden.';

  @override
  String get offline_action_unavailable =>
      'Du bist offline — versuche es erneut, sobald du wieder online bist.';

  @override
  String get offline_categories_body =>
      'Verbinden Sie sich mit dem Internet, um Kategorien zu verwalten.';

  @override
  String get offline_trail_search_body =>
      'Verbinde dich mit dem Internet, um nach Routen zu suchen. Heruntergeladene Routen sind verfügbar.';

  @override
  String get selected_location => 'Ausgewählter Ort';

  @override
  String distance_from_your_location(String distance) {
    return '$distance von deinem Standort';
  }

  @override
  String get plan_route_from_here => 'Route von hier planen';

  @override
  String get recent_searches => 'Letzte Suchanfragen';

  @override
  String get clear_search_history => 'Suchverlauf löschen';

  @override
  String get clear_search_history_confirm =>
      'Alle letzten Suchanfragen entfernen?';

  @override
  String get destination => 'Ziel';

  @override
  String get show_track => 'Show track';

  @override
  String get add_comment => 'Kommentar hinzufügen';

  @override
  String get edit_comment => 'Kommentar bearbeiten';

  @override
  String get post_comment => 'Posten';

  @override
  String get delete_comment_confirm =>
      'Diesen Kommentar löschen? Das kann nicht rückgängig gemacht werden.';

  @override
  String get discard_comment_confirm => 'Deinen Kommentar verwerfen?';

  @override
  String get error_saving_comment =>
      'Dein Kommentar konnte nicht gespeichert werden. Versuche es erneut.';

  @override
  String get error_deleting_comment => 'Fehler beim Löschen des Kommentars';

  @override
  String get comment_placeholder => 'Schreibe einen Kommentar…';

  @override
  String get create => 'Erstellen';

  @override
  String get new_list => 'Neue Liste';

  @override
  String get edit_list => 'Liste bearbeiten';

  @override
  String get create_list => 'Liste erstellen';

  @override
  String get create_list_description =>
      'Fasse Routen zu einer Sammlung zusammen, etwa eine Mehrtagestour oder deine Lieblingsrouten.';

  @override
  String get list_image_add => 'Bild hinzufügen';

  @override
  String get list_image_change => 'Bild ändern';

  @override
  String get list_image_remove => 'Bild entfernen';

  @override
  String get list_image_too_large =>
      'Dieses Bild ist zu groß. Wähle eines unter 5 MB.';

  @override
  String get list_add_trails => 'Routen hinzufügen';

  @override
  String get list_reorder_trails_hint =>
      'Lange drücken und ziehen, um Routen neu zu ordnen.';

  @override
  String get manage_lists => 'Listen verwalten';

  @override
  String get no_own_lists => 'Du hast noch keine Listen';

  @override
  String get list_no_trails => 'Diese Liste enthält noch keine Routen.';

  @override
  String list_hidden_trails(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Diese Liste enthält auch $count Routen, die du nicht sehen kannst. Sie bleiben in der Liste.',
      one: 'Diese Liste enthält auch 1 Route, die du nicht sehen kannst. Sie bleibt in der Liste.',
    );
    return '$_temp0';
  }

  @override
  String get search_trails => 'Routen suchen…';

  @override
  String get your_trails => 'Deine Routen';

  @override
  String get public_federation_hint =>
      'Öffentliche Inhalte werden auch an deine Follower auf anderen Servern geschickt. Stellst du sie wieder auf privat, bleiben diese Kopien bestehen. Nur Löschen entfernt sie.';

  @override
  String get private_federation_hint =>
      'Bereits an andere Server geschickte Kopien bleiben dort bestehen. Nur Löschen entfernt sie.';

  @override
  String list_private_trails_confirm(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Diese Liste ist öffentlich, aber $count deiner Routen darin sind privat. Andere sehen diese Routen nur, wenn du sie auch veröffentlichst.',
      one: 'Diese Liste ist öffentlich, aber 1 deiner Routen darin ist privat. Andere sehen diese Route nur, wenn du sie auch veröffentlichst.',
    );
    return '$_temp0';
  }

  @override
  String get keep_private => 'Privat lassen';

  @override
  String get make_public => 'Veröffentlichen';

  @override
  String get list_saved_successfully => 'Liste gespeichert';

  @override
  String get error_saving_list => 'Fehler beim Speichern der Liste';

  @override
  String get error_loading_list => 'Die Liste konnte nicht geladen werden.';

  @override
  String get error_deleting_list => 'Fehler beim Löschen der Liste';

  @override
  String get delete_list_confirm =>
      'Möchtest du diese Liste wirklich löschen? Die Routen in der Liste sind danach weiterhin verfügbar.';

  @override
  String get discard_list_confirm =>
      'Deine Änderungen an dieser Liste verwerfen?';

  @override
  String get no_notifications => 'Keine Benachrichtigungen';

  @override
  String get mark_all_as_read => 'Alle als gelesen markieren';

  @override
  String get notification_unread => 'Ungelesen';

  @override
  String get error_marking_notifications =>
      'Nicht alle Benachrichtigungen konnten als gelesen markiert werden.';

  @override
  String get offline_notifications_body =>
      'Deine Benachrichtigungen erscheinen hier, sobald du wieder online bist.';

  @override
  String notification_trail_share(String user) {
    return '$user hat eine Route mit dir geteilt';
  }

  @override
  String notification_list_share(String user) {
    return '$user hat eine Liste mit dir geteilt';
  }

  @override
  String get notification_new_follower => 'Du hast einen neuen Follower';

  @override
  String notification_trail_comment(String user, String trail) {
    return '$user hat deine Route „$trail“ kommentiert';
  }

  @override
  String notification_trail_like(String user, String trail) {
    return '$user gefällt deine Route „$trail“';
  }

  @override
  String notification_summit_log_create(String user, String trail) {
    return '$user hat einen Gipfelbuch-Eintrag zu deiner Route „$trail“ erstellt';
  }

  @override
  String notification_comment_mention(String user) {
    return '$user hat dich in einem Kommentar erwähnt';
  }

  @override
  String notification_trail_mention(String user) {
    return '$user hat dich in einer Route erwähnt';
  }

  @override
  String notification_summit_log_mention(String user) {
    return '$user hat dich in einem Gipfelbuch-Eintrag erwähnt';
  }

  @override
  String notification_unknown(String user) {
    return 'Neue Benachrichtigung von $user';
  }

  @override
  String get share_trail => 'Route teilen';

  @override
  String get share_list => 'Liste teilen';

  @override
  String get share_search_hint => 'Name oder @nutzer@server';

  @override
  String get share_nobody_found => 'Niemand weiteres gefunden';

  @override
  String get shared_with => 'Geteilt mit';

  @override
  String get not_shared => 'Mit niemandem geteilt';

  @override
  String get can_view => 'Ansehen';

  @override
  String get can_edit => 'Bearbeiten';

  @override
  String get share_remote_view_only =>
      'Personen auf anderen Servern können nur ansehen.';

  @override
  String get share_trail_must_be_public =>
      'Eine Route muss öffentlich sein, um sie mit Personen auf anderen Servern zu teilen.';

  @override
  String get share_list_must_be_public =>
      'Eine Liste muss öffentlich sein, um sie mit Personen auf anderen Servern zu teilen.';

  @override
  String get share_list_info =>
      'Wenn du eine Liste teilst, teilst du mit Personen auf deinem Server auch deine privaten Routen darin. Personen auf anderen Servern sehen nur öffentliche Routen.';

  @override
  String stop_sharing_confirm(String user) {
    return 'Nicht mehr mit $user teilen?';
  }

  @override
  String get stop_sharing_list_note =>
      'Routen, die mit der Liste geteilt wurden, bleiben geteilt.';

  @override
  String get public_access => 'Öffentlicher Zugriff';

  @override
  String get link_access_limited => 'Begrenzt';

  @override
  String get link_access_limited_description =>
      'Nur Personen mit Zugriff können den Link öffnen';

  @override
  String get link_access_everyone => 'Jeder mit dem Link';

  @override
  String get link_access_everyone_description =>
      'Jeder im Internet, der den Link hat, kann diese Route sehen';

  @override
  String get share_public_hint => 'Öffentlich: Jeder kann den Link öffnen.';

  @override
  String get share_list_private_hint =>
      'Nur Personen mit Zugriff können den Link öffnen.';

  @override
  String get link_copied => 'Link kopiert';

  @override
  String get error_sharing => 'Die Änderung konnte nicht gespeichert werden.';

  @override
  String get error_loading_shares =>
      'Es konnte nicht geladen werden, mit wem geteilt wird.';

  @override
  String get error_sharing_list_trails =>
      'Die Liste ist geteilt, aber nicht alle deine privaten Routen darin.';

  @override
  String share_new_trails_confirm(int count, String names) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Diese Liste können auch andere öffnen ($names), die $count privaten Routen, die du hinzufügst, aber nicht. Auch die Routen teilen?',
      one:
          'Diese Liste können auch andere öffnen ($names), die private Route, die du hinzufügst, aber nicht. Auch die Route teilen?',
    );
    return '$_temp0';
  }

  @override
  String get dont_share => 'Nicht teilen';

  @override
  String get error_sharing_trails =>
      'Die Liste wurde gespeichert, aber die Routen konnten nicht geteilt werden.';

  @override
  String shared_by_view(String user) {
    return 'Von $user geteilt. Du kannst sie ansehen.';
  }

  @override
  String shared_by_edit(String user) {
    return 'Von $user geteilt. Du kannst sie bearbeiten.';
  }

  @override
  String get export => 'Exportieren';

  @override
  String get export_trail => 'Route exportieren';

  @override
  String get export_format => 'Dateiformat';

  @override
  String get export_include => 'Einschließen';

  @override
  String get export_zip_hint =>
      'Mit Fotos oder Gipfelbuch erhältst du eine ZIP-Datei.';

  @override
  String get needs_connection => 'Braucht eine Verbindung';

  @override
  String get export_saved => 'Route exportiert';

  @override
  String get error_exporting_trail =>
      'Die Route konnte nicht exportiert werden.';

  @override
  String get select_all => 'Alle auswählen';

  @override
  String get deselect_all => 'Alle abwählen';

  @override
  String selected_of_total(int selected, int total) {
    return '$selected von $total ausgewählt';
  }

  @override
  String get take_photo => 'Foto aufnehmen';

  @override
  String get photo_waypoint_failed =>
      'Das Foto konnte nicht hinzugefügt werden.';

  @override
  String get camera_unavailable =>
      'Die Kamera konnte nicht geöffnet werden. Prüfe die Kameraberechtigung in den Einstellungen.';

  @override
  String exit_deletes_photos(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Beim Beenden ohne Speichern werden deine $count aufgenommenen Fotos gelöscht.',
      one: 'Beim Beenden ohne Speichern wird dein aufgenommenes Foto gelöscht.',
    );
    return '$_temp0';
  }

  @override
  String get navigation => 'Navigation';

  @override
  String get off_route_title => 'Du hast die Route verlassen';

  @override
  String off_route_distance(String distance) {
    return 'Die Route ist $distance entfernt';
  }

  @override
  String get off_route_alert => 'Warnung abseits der Route';

  @override
  String get off_route_alert_description =>
      'Vibriert und zeigt eine Meldung, wenn du während der Navigation die Route verlässt.';

  @override
  String get arrival_alert => 'Hinweis bei Ankunft';

  @override
  String get arrival_alert_description =>
      'Vibriert und zeigt eine Meldung, wenn du während der Navigation das Ende der Route erreichst.';

  @override
  String get distance_to_end => 'Bis zum Ziel';

  @override
  String get maneuver_start => 'Der Route folgen';

  @override
  String get maneuver_straight => 'Geradeaus weiter';

  @override
  String get maneuver_slight_right => 'Leicht rechts abbiegen';

  @override
  String get maneuver_right => 'Rechts abbiegen';

  @override
  String get maneuver_sharp_right => 'Scharf rechts abbiegen';

  @override
  String get maneuver_u_turn => 'Umkehren';

  @override
  String get maneuver_sharp_left => 'Scharf links abbiegen';

  @override
  String get maneuver_left => 'Links abbiegen';

  @override
  String get maneuver_slight_left => 'Leicht links abbiegen';

  @override
  String get maneuver_ramp_right => 'Rechts auf die Auffahrt';

  @override
  String get maneuver_ramp_left => 'Links auf die Auffahrt';

  @override
  String get maneuver_exit_right => 'Ausfahrt rechts nehmen';

  @override
  String get maneuver_exit_left => 'Ausfahrt links nehmen';

  @override
  String get maneuver_keep_right => 'Rechts halten';

  @override
  String get maneuver_keep_left => 'Links halten';

  @override
  String get maneuver_enter_roundabout => 'In den Kreisverkehr einfahren';

  @override
  String get maneuver_exit_roundabout => 'Kreisverkehr verlassen';

  @override
  String get maneuver_ferry => 'Fähre nehmen';

  @override
  String get maneuver_leave_ferry => 'Fähre verlassen';

  @override
  String get maneuver_merge_right => 'Rechts einordnen';

  @override
  String get maneuver_merge_left => 'Links einordnen';

  @override
  String get turn_cues => 'Abbiegehinweise';

  @override
  String get turn_cues_description =>
      'Vibriert und zeigt eine Meldung kurz vor dem Abbiegen während der Navigation.';

  @override
  String turn_cue_then(String distance, String instruction) {
    return 'Nach weiteren $distance: $instruction';
  }

  @override
  String spoken_turn_meters(int count, String instruction) {
    return 'In $count Metern: $instruction';
  }

  @override
  String spoken_turn_feet(int count, String instruction) {
    return 'In $count Fuß: $instruction';
  }

  @override
  String spoken_then_meters(int count, String instruction) {
    return 'Dann nach $count Metern: $instruction';
  }

  @override
  String spoken_then_feet(int count, String instruction) {
    return 'Dann nach $count Fuß: $instruction';
  }

  @override
  String get spoken_instructions => 'Sprachansagen';

  @override
  String get spoken_instructions_description =>
      'Sagt während der Navigation jede Abbiegung an und meldet, wenn du die Route verlässt. Andere Töne werden dabei leiser.';

  @override
  String get spoken_instructions_no_voice =>
      'Auf deinem Gerät fehlt eine Offline-Stimme für die Ansagen. Stattdessen vibriert es oder zeigt eine Meldung.';

  @override
  String get mute_voice => 'Stimme stummschalten';

  @override
  String get unmute_voice => 'Stimme einschalten';

  @override
  String get statistics => 'Statistics';

  @override
  String get statistics_activities => 'Activities';

  @override
  String statistics_activity_count(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n activities',
      one: '1 activity',
    );
    return '$_temp0';
  }

  @override
  String get statistics_all_categories => 'All categories';

  @override
  String get statistics_all_time => 'All time';

  @override
  String get statistics_period => 'Period';

  @override
  String get statistics_empty_title => 'Nothing counted yet';

  @override
  String get statistics_empty_body =>
      'An activity counts once you mark its trail as completed or add a summit log. Recorded trails count on the day of the recording.';

  @override
  String get statistics_empty_action => 'Trails not completed';

  @override
  String get statistics_no_match_title => 'No activities here';

  @override
  String get statistics_no_match_body => 'Try another year or category.';

  @override
  String get statistics_show_all_categories => 'Show all categories';

  @override
  String get statistics_trail_unavailable => 'Trail not available';

  @override
  String get offline_statistics_body =>
      'Connect to the internet to see your statistics.';

  @override
  String get statistics_show_all_routes => 'Show all routes';

  @override
  String statistics_without_route(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n activities without a route',
      one: '1 activity without a route',
    );
    return '$_temp0';
  }

  @override
  String get statistics_by_month => 'By month';

  @override
  String get statistics_by_year => 'By year';

  @override
  String get statistics_by_category => 'By category';

  @override
  String get statistics_no_category => 'No category';

  @override
  String get spoken_start => 'Los geht\'s';

  @override
  String get spoken_arrival => 'Route geschafft';
}
