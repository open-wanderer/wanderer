// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Polish (`pl`).
class AppLocalizationsPl extends AppLocalizations {
  AppLocalizationsPl([String locale = 'pl']) : super(locale);

  @override
  String get about => 'Na temat';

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
  String get appearance => 'Appearance';

  @override
  String get account => 'Account';

  @override
  String get account_delete_confirm =>
      'Za chwilę usuniesz swoje konto. Wszystkie twoje szlaki zostaną usunięte. Czy chcesz kontynuować?';

  @override
  String get account_privacy => 'Prywatność konta';

  @override
  String get add_bio => 'Dodaj biogram';

  @override
  String get add_waypoint => 'Dodaj Punkt';

  @override
  String get after => 'Po';

  @override
  String get all => 'All';

  @override
  String get altitude => 'Wysokość';

  @override
  String get author => 'Autor';

  @override
  String get average_speed => 'Śr. prędkość';

  @override
  String get background_location_body =>
      'wanderer collects location data in the background so your trail keeps recording when the screen is off or the app is closed. Your recorded track stays on your device until you choose to save the trail.\n\nAndroid only offers this in system settings: open Permissions → Location and choose \"Allow all the time\".';

  @override
  String get background_location_confirm => 'Open settings';

  @override
  String get background_location_title => 'Keep recording in the background';

  @override
  String get basic_info => 'Podstawowe informacje';

  @override
  String get before => 'Przed';

  @override
  String get by => 'przez';

  @override
  String get cancel => 'Anuluj';

  @override
  String get discard => 'Discard';

  @override
  String get discard_trail_confirm => 'Discard this trail and its changes?';

  @override
  String card(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Karty',
      one: 'Karta',
    );
    return '$_temp0';
  }

  @override
  String get categories => 'Kategorie';

  @override
  String get category => 'Kategoria';

  @override
  String get change_email => 'Zmień adres e-mail';

  @override
  String get change_password => 'Zmień hasło';

  @override
  String get clear_all => 'Wyczyść wszystko';

  @override
  String get close => 'Zamknij';

  @override
  String comment(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Komentarze',
      one: 'Komentarz',
    );
    return '$_temp0';
  }

  @override
  String get completed => 'Zakończono';

  @override
  String get completion_status => 'Stan ukończenia';

  @override
  String get confirm_deletion => 'Potwierdź usunięcie';

  @override
  String get couldnt_start_navigation =>
      'Couldn\'t start navigation. Check your connection and try again.';

  @override
  String get location_services_disabled =>
      'Location services are disabled. Please enable GPS to use navigation.';

  @override
  String get location_permission_denied =>
      'Location permission is required for navigation.';

  @override
  String get location_permission_permanently_denied =>
      'Location permission is permanently denied. Please enable it in Settings.';

  @override
  String get location_unavailable =>
      'Unable to determine your location. Please try again.';

  @override
  String get copy_link => 'Kopiuj link';

  @override
  String get create_waypoint => 'Utwórz punkt trasy';

  @override
  String get creation_date => 'Data dodania';

  @override
  String get current_password => 'Obecne hasło';

  @override
  String get danger_zone => 'Strefa niebezpieczna';

  @override
  String get date => 'Data';

  @override
  String get delete => 'Usuń';

  @override
  String get not_now => 'Not now';

  @override
  String get open => 'Open';

  @override
  String get delete_account => 'Usuń Konto';

  @override
  String get delete_trail_confirm =>
      'Czy na pewno chcesz usunąć ten szlak? Ta akcja jest nieodwracalna.';

  @override
  String get delete_blocked_while_uploading =>
      'This trail is uploading right now. Wait for the upload to finish, then try again.';

  @override
  String get delete_unsynced_trail_confirm =>
      'Delete this trail? It hasn\'t been uploaded yet, so this can\'t be undone.';

  @override
  String get delete_needs_connection =>
      'This trail is already on the server. Connect to the internet to delete it.';

  @override
  String get description => 'Opis';

  @override
  String get difficult => 'Trudna';

  @override
  String get difficulty => 'Trudność';

  @override
  String get directions => 'Kierunki';

  @override
  String get distance => 'Dystans';

  @override
  String get download => 'Pobierz';

  @override
  String get duration => 'Czas trwania';

  @override
  String get easy => 'Łatwy';

  @override
  String get edit => 'Edytuj';

  @override
  String get edit_needs_connection =>
      'Editing works on the server copy of this trail. Connect to the internet to edit it.';

  @override
  String get edit_waypoint => 'Edytuj Punkt';

  @override
  String get edited => 'edytowany';

  @override
  String get elevation_gain => 'Przyrost wysokości';

  @override
  String get elevation_loss => 'Strata wysokości';

  @override
  String get elevation_no_terrain_data =>
      'There is no usable terrain data for this track. Nothing was changed.';

  @override
  String get elevation_profile => 'Elevation Profile';

  @override
  String get elevation_update_failed =>
      'The elevation could not be updated. Nothing was changed.';

  @override
  String get elevation_updated => 'Elevation updated';

  @override
  String get email => 'E-mail';

  @override
  String get email_not_unique => 'This email address is already in use.';

  @override
  String get email_updated => 'Email zaktualizowany';

  @override
  String get error_deleting_trail => 'Error deleting trail';

  @override
  String get error_reading_file => 'Błąd wczytywania pliku';

  @override
  String get error_saving_settings => 'Error saving settings';

  @override
  String get error_saving_trail => 'Błąd podczas zapisywania szlaku';

  @override
  String get error_updating_password => 'Błąd podczas aktualizacji hasła';

  @override
  String get explore => 'Eksploruj';

  @override
  String get exit_navigation => 'Exit';

  @override
  String get stop_navigation_confirm =>
      'Stop navigation and return to the trail?';

  @override
  String get stop_recording => 'Zatrzymaj nagrywanie';

  @override
  String get stop_recording_confirm => 'Zatrzymać nagrywanie?';

  @override
  String get search_this_area => 'Search this area';

  @override
  String get filter_category_deselect_hint =>
      'Press and hold to deselect a category';

  @override
  String get filter_tags => 'Filtruj tagi';

  @override
  String get filter_trails => 'Filter trails';

  @override
  String get finish => 'Zakończ';

  @override
  String get finish_disabled_hint =>
      'Add at least 2 anchors to finish your route.';

  @override
  String get follow => 'Obserwuj';

  @override
  String get followers => 'Obserwujący';

  @override
  String get following => 'Obserwowane';

  @override
  String get from_photos => 'Ze zdjęć';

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
  String get help => 'Pomoc';

  @override
  String get hiking => 'Wędrówka';

  @override
  String get home => 'Strona główna';

  @override
  String get icon => 'Ikona';

  @override
  String get imperial => 'Anglosaskie';

  @override
  String get joined => 'Dołączono';

  @override
  String get language => 'Język';

  @override
  String get latitude => 'Szerokość';

  @override
  String get like_status => 'Status polubień';

  @override
  String get liked => 'Polubiony';

  @override
  String get likes => 'Polubienia';

  @override
  String list(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Listy',
      one: 'Lista',
    );
    return '$_temp0';
  }

  @override
  String get location => 'Lokalizacja';

  @override
  String get locations => 'Locations';

  @override
  String get center_on_my_location => 'Center on my location';

  @override
  String get location_tracking_notification_title => 'wanderer';

  @override
  String get location_tracking_notification_text => 'Recording your trail';

  @override
  String location_tracking_notification_text_navigating(String trail) {
    return 'Navigating $trail';
  }

  @override
  String get login => 'Zaloguj się';

  @override
  String get logout => 'Wyloguj';

  @override
  String get longitude => 'Wysokość';

  @override
  String get map => 'Mapa';

  @override
  String get metric => 'Metryczne';

  @override
  String get moderate => 'Średni';

  @override
  String get my_account => 'Moje konto';

  @override
  String in_distance(String distance) {
    return 'in $distance';
  }

  @override
  String get name => 'Nazwa';

  @override
  String get navigate => 'Navigate';

  @override
  String get new_password => 'Nowe hasło';

  @override
  String get new_password_success => 'Nowe hasło zostało ustawione';

  @override
  String get new_trail => 'Nowy szlak';

  @override
  String get trail_source_planner => 'Open trail planner';

  @override
  String get trail_source_planner_description =>
      'Draw a new route on the map, waypoint by waypoint.';

  @override
  String get trail_source_record => 'Record trail';

  @override
  String get trail_source_record_description =>
      'Track your live coordinates and log your journey in real-time.';

  @override
  String get trail_source_import => 'Import file';

  @override
  String get trail_source_import_description =>
      'Upload GPX, KML, KMZ, TCX or FIT files directly from your device storage.';

  @override
  String get trail_source_import_error => 'Could not import file';

  @override
  String get trail_source_offline_import_error =>
      'Only GPX files can be imported offline';

  @override
  String get no_comments_so_far => 'Nie ma jeszcze komentarzy';

  @override
  String get no_data => 'Brak danych';

  @override
  String get no_description_for_now => 'Nie ma jeszcze opisu';

  @override
  String get no_difficulty => 'Not specified';

  @override
  String get no_gps_data_in_image => 'No GPS data in image';

  @override
  String get no_preference => 'Brak preferencji';

  @override
  String get no_trails_found => 'No trails found';

  @override
  String get not_completed => 'Nie dokończono';

  @override
  String get notifications => 'Powiadomienia';

  @override
  String get only_me => 'Tylko ja';

  @override
  String get or => 'lub';

  @override
  String get own_trails_empty_body =>
      'Trails you record or save offline appear here, and upload automatically once you\'re back online.';

  @override
  String get own_trails_empty_title => 'Nothing saved yet';

  @override
  String get own_trails_offline_banner =>
      'Offline — showing only trails on this device.';

  @override
  String get trails_on_device => 'Trails (on device)';

  @override
  String get pause => 'Pause';

  @override
  String get password => 'Hasło';

  @override
  String get password_confirm => 'Potwierdź hasło';

  @override
  String get passwords_must_match => 'Hasła muszą być takie same';

  @override
  String photo_copy_failed_toast(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Trail saved, but $count photos couldn\'t be saved.',
      one: 'Trail saved, but 1 photo couldn\'t be saved.',
    );
    return '$_temp0';
  }

  @override
  String get photos => 'Zdjęcia';

  @override
  String photos_skipped_no_gps(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos skipped — no GPS data',
      one: '1 photo skipped — no GPS data',
    );
    return '$_temp0';
  }

  @override
  String get privacy => 'Prywatność';

  @override
  String get private => 'Prywatne';

  @override
  String get profile => 'Profil';

  @override
  String get public => 'Publiczny';

  @override
  String get reached_end_of_trail => 'You\'ve reached the end of the trail.';

  @override
  String get register => 'Zarejestruj';

  @override
  String get reorder_photos_hint => 'Long-press and drag to reorder photos.';

  @override
  String get reset => 'Reset';

  @override
  String get resume => 'Resume';

  @override
  String resume_navigation_prompt(String trail) {
    return 'Resume navigation on $trail?';
  }

  @override
  String get resume_recording_prompt => 'Wznowić nagrywanie?';

  @override
  String route(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Trasy',
      one: 'Trasa',
    );
    return '$_temp0';
  }

  @override
  String get follow_roads => 'Follow roads';

  @override
  String get follow_roads_description =>
      'Snap the recorded path to the nearest roads and trails.';

  @override
  String get recalculate_heights => 'Recalculate heights';

  @override
  String get recalculate_heights_description =>
      'Replace recorded GPS elevation with more accurate values from the map.';

  @override
  String get track_transform_failed =>
      'Couldn\'t adjust the track. Check your connection and try again.';

  @override
  String get save => 'Zapisz';

  @override
  String get save_track => 'Save track';

  @override
  String get search => 'Search';

  @override
  String get search_for_trails_places => 'Szukaj szlaków lub miejsc';

  @override
  String get select_date => 'Select date';

  @override
  String get settings => 'Ustawienia';

  @override
  String get settings_notification_comment_mention =>
      'Ktoś wspomniał o tobie w komentarzu';

  @override
  String get settings_notification_list_share => 'Ktoś udostępnił tobie listę';

  @override
  String get settings_notification_new_follower => 'Masz nowego obserwującego';

  @override
  String get settings_notification_summit_log_create =>
      'Ktoś utworzył dziennik szczytu na twoim szlaku';

  @override
  String get settings_notification_summit_log_mention =>
      'Ktoś wspomniał o tobie w dzienniku szczytu';

  @override
  String get settings_notification_trail_comment =>
      'Ktoś skomentował twój szlak';

  @override
  String get settings_notification_trail_like => 'Ktoś polubił twój szlak';

  @override
  String get settings_notification_trail_mention =>
      'Ktoś wspomniał o tobie w szlaku';

  @override
  String get settings_notification_trail_share => 'Ktoś udostępnił tobie szlak';

  @override
  String get settings_privacy_account_private =>
      'Tylko ty możesz zobaczyć swój profil. Nie będziesz się pojawiać w wynikach wyszukiwania. Inni użytkownicy nie mogą cię obserwować ani udostępniać ci szlaków. Wciąż możesz publikować szlaki i listy.';

  @override
  String get settings_privacy_account_public =>
      'Wszyscy mogą zobaczyć twój profil. Będziesz się pojawiać w wynikach wyszukiwania. Inni użytkownicy mogą cię obserwować i udostępniać ci szlaki.';

  @override
  String get settings_privacy_lists_private =>
      'Domyślnie, twoje listy są prywatne. Nikt poza tobą nie będzie mógł ich zobaczyć. Zawsze możesz zmieniać to ustawienie, osobno dla każdej listy.';

  @override
  String get settings_privacy_lists_public =>
      'Domyślnie, twoje listy są publiczne. Każdy będzie mógł je zobaczyć. Zawsze możesz zmieniać to ustawienie, osobno dla każdej listy.';

  @override
  String get settings_privacy_trails_private =>
      'Domyślnie, twoje szlaki są prywatne. Nikt poza tobą nie będzie mógł ich zobaczyć. Zawsze możesz zmieniać to ustawienie, osobno dla każdego szlaku.';

  @override
  String get settings_privacy_trails_public =>
      'Domyślnie, twoje szlaki są publiczne. Każdy będzie mógł je zobaczyć. Zawsze możesz zmieniać to ustawienie, osobno dla każdego szlaku.';

  @override
  String get share => 'Udostępnij';

  @override
  String get share_profile => 'Udostępnij profil';

  @override
  String get shared => 'Udostępniono';

  @override
  String get shortcut_new_trail => 'New trail';

  @override
  String get show_on_map => 'Pokaż na mapie';

  @override
  String signout_unsynced_warning(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'You have $count trails not uploaded yet. Signing out won\'t delete them — they\'ll be here when you sign back in — but they won\'t upload until then.',
      one: 'You have 1 trail not uploaded yet. Signing out won\'t delete it — it\'ll be here when you sign back in — but it won\'t upload until then.',
    );
    return '$_temp0';
  }

  @override
  String get slogan => 'Twoje szlaki. Twoje dane. Twój serwer.';

  @override
  String get sort => 'Sortowanie';

  @override
  String get speed => 'Prędkość';

  @override
  String get start => 'Start';

  @override
  String get subcategories => 'Podkategorie';

  @override
  String get summit_book => 'Logbook';

  @override
  String get sync_discard_draft_confirm =>
      'Delete this recording? It hasn\'t been uploaded anywhere.';

  @override
  String get sync_draft => 'Draft';

  @override
  String get sync_failed => 'Upload failed · Tap to retry';

  @override
  String get sync_pending => 'Waiting to upload';

  @override
  String get sync_section_failed_body =>
      'The upload didn\'t go through. Try again.';

  @override
  String get sync_section_pending_online_body =>
      'Uploads automatically in a moment.';

  @override
  String get sync_section_uploading_body =>
      'Sending this trail to your server.';

  @override
  String get sync_section_draft_body =>
      'This recording is only on this device.';

  @override
  String get sync_section_draft_title => 'Not uploaded yet';

  @override
  String get sync_section_failed_title => 'Upload failed';

  @override
  String get sync_section_pending_offline_body =>
      'Uploads when you\'re back online';

  @override
  String get sync_section_retry => 'Retry';

  @override
  String get sync_section_upload => 'Upload';

  @override
  String get sync_section_upload_now => 'Upload now';

  @override
  String get sync_uploading => 'Uploading…';

  @override
  String get tags => 'Tagi';

  @override
  String get theme_dark => 'Dark';

  @override
  String get theme_light => 'Light';

  @override
  String get theme_system => 'Follow system';

  @override
  String get time_in_motion => 'Time in Motion';

  @override
  String trail(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Szlaki',
      one: 'Szlak',
      many: 'Szlaków',
      few: 'Szlaki',
    );
    return '$_temp0';
  }

  @override
  String get trail_saved_successfully => 'Szlak pomyślnie zapisany';

  @override
  String get trail_not_on_this_device =>
      'This trail is no longer on this device.';

  @override
  String get trail_uploaded_reopen_to_edit =>
      'This trail finished uploading. Re-open it from your trails to keep editing.';

  @override
  String get some_waypoints_failed_to_save =>
      'Trail saved, but some waypoints failed to save';

  @override
  String get units => 'Jednostki';

  @override
  String get update_elevation_with_terrain_data =>
      'Update elevation with terrain data';

  @override
  String get users => 'Users';

  @override
  String get username => 'Nazwa Użytkownika';

  @override
  String get username_not_unique =>
      'This username is already taken. Please try another.';

  @override
  String get visibilty_status => 'Status widoczności';

  @override
  String get web => 'Web';

  @override
  String waypoints(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Punktów',
      one: 'Punkt',
      many: 'Punktów',
      few: 'Punkty',
    );
    return '$_temp0';
  }

  @override
  String get welcome_to => 'Welcome to';

  @override
  String get wrong_username_or_password => 'Zła nazwa użytkownika lub hasło';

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
  String get server_incompatible_title => 'Server not supported';

  @override
  String get server_incompatible =>
      'This server runs a version of wanderer that the app does not support. Signing in becomes possible once it is updated.';

  @override
  String server_incompatible_version(String version) {
    return 'Server version: $version';
  }

  @override
  String get server_incompatible_docs => 'How to update the server';

  @override
  String get server_incompatible_signed_out =>
      'You were signed out because this server is too old for this version of the app. Your downloaded trails and recordings stay on this device. You can use them again after the server is updated and you sign in.';

  @override
  String get you_have_arrived => 'You\'ve arrived';

  @override
  String get settings_categories_confirm_disable_title => 'Hide this category?';

  @override
  String get settings_categories_confirm_disable_subcategory_title =>
      'Hide this subcategory?';

  @override
  String settings_categories_confirm_disable_body(int count) {
    return '$count of your trails use this category. They will stay published but this filter will be hidden.';
  }

  @override
  String get settings_categories_confirm_view_trails => 'View trails';

  @override
  String get settings_categories_confirm_disable_confirm => 'Disable anyway';

  @override
  String get settings_categories_empty_title => 'No subcategories';

  @override
  String get settings_categories_empty_body =>
      'This category has no subcategories to configure.';

  @override
  String get settings_categories_reorder_hint =>
      'Categories control which trail types you see and in what order. Turn one off to hide it as a filter — your trails stay published, they just won\'t appear under that category. Tap a category to manage its subcategories individually.\n\nTo change the order, press and hold a row, then drag it to a new position. The order you set here is reflected everywhere categories are shown.';

  @override
  String get something_went_wrong => 'Something went wrong';

  @override
  String get technical_details => 'Technical Details';

  @override
  String get link => 'Link';

  @override
  String get url => 'URL';

  @override
  String get open_in_new_tab => 'Otwórz w nowej zakładce';

  @override
  String get remove => 'Remove';

  @override
  String get remove_download_confirm_body =>
      'This removes the downloaded copy from this device. The trail itself is not deleted — you\'ll need to download it again to use it offline.';

  @override
  String get apply => 'Apply';

  @override
  String get add_at_least_2_anchors_hint =>
      'Add at least 2 anchors to see the elevation profile.';

  @override
  String get reverse_direction => 'Odwróć kierunek';

  @override
  String get delete_all => 'Delete all';

  @override
  String get auto_routing => 'Auto-routing';

  @override
  String get auto_routing_hint =>
      'Automatically follow roads and paths between anchors.';

  @override
  String get travel_profile => 'Travel profile';

  @override
  String get no_elevation_data => 'No elevation data';

  @override
  String get available_offline => 'Available offline';

  @override
  String get no_lists_found => 'No lists found';

  @override
  String get search_lists => 'Search lists…';

  @override
  String get search_for_a_location => 'Search for a location';

  @override
  String no_results_for_query(String query) {
    return 'No results for \"$query\"';
  }

  @override
  String get filter => 'Filter';

  @override
  String get no_bio_yet => 'No bio yet.';

  @override
  String get show_more => 'Show more';

  @override
  String get show_less => 'Show less';

  @override
  String get feed => 'Feed';

  @override
  String get profile_feed_empty_own => 'Nie masz jeszcze aktywności.';

  @override
  String profile_feed_empty_other(String username) {
    return '$username nie ma jeszcze aktywności.';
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
      'Lists group trails into collections, like a multi-day trek or your local favorites. You can create them in the web app.';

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
  String get library_empty_title => 'No downloaded trails';

  @override
  String get library_empty_body =>
      'Trails you download are kept here so you can open them offline.';

  @override
  String get library_empty_search_body =>
      'Try a different search term or clear your filters.';

  @override
  String get search_location => 'Search location';

  @override
  String no_servers_match_query(String query) {
    return 'No servers match \"$query\"';
  }

  @override
  String get use_custom_url_instead => 'Use custom URL instead';

  @override
  String get reset_elevation_data => 'Reset elevation data';

  @override
  String get select_instance => 'Select Instance';

  @override
  String get enter_server_url_hint => 'Enter server URL (e.g. wanderer.to)';

  @override
  String get last_used => 'Last used';

  @override
  String get community_instances => 'Community instances';

  @override
  String get search_library => 'Search library…';

  @override
  String language_and_units(String language, String units) {
    return '$language & $units';
  }

  @override
  String get edit_route => 'Edytuj trasę';

  @override
  String get undo => 'Undo';

  @override
  String get redo => 'Redo';

  @override
  String get bold => 'Bold';

  @override
  String get italic => 'Italic';

  @override
  String get underline => 'Underline';

  @override
  String get bullet_list => 'Bullet list';

  @override
  String get ordered_list => 'Ordered list';

  @override
  String get blockquote => 'Blockquote';

  @override
  String get library => 'Library';

  @override
  String get settings_offline_regions_title => 'Offline Maps/Regions';

  @override
  String get regions_search_hint => 'Search regions';

  @override
  String get regions_dem_toggle_label => 'Download elevation data (DEM)';

  @override
  String get regions_dem_toggle_caption =>
      'Adds hillshading; increases download size';

  @override
  String get regions_update_available => 'Update available';

  @override
  String get regions_update_action => 'Update';

  @override
  String get regions_retry => 'Retry';

  @override
  String get regions_not_yet_available => 'Not yet available';

  @override
  String get regions_build_failed => 'Build failed';

  @override
  String regions_delete_confirm_title(String name) {
    return 'Delete $name?';
  }

  @override
  String get regions_delete_confirm_body =>
      'This removes the downloaded map and elevation data for this region. You\'ll need to download it again to use it offline.';

  @override
  String get regions_delete_confirm_action => 'Delete';

  @override
  String regions_disk_usage_summary(String size, num count) {
    return '$size used across $count downloaded region(s)';
  }

  @override
  String get regions_empty_search_title => 'No matching regions';

  @override
  String get regions_empty_search_body => 'Try a different search term.';

  @override
  String get regions_empty_catalog_title => 'No offline regions available';

  @override
  String get regions_empty_catalog_body =>
      'Ask your Wanderer instance administrator to configure downloadable regions.';

  @override
  String get regions_vector_tile_title => 'Vector';

  @override
  String get regions_dem_tile_title => 'Elevation data';

  @override
  String get regions_download_failed => 'Download failed';

  @override
  String get regions_dem_locked_subtitle => 'Download map data first';

  @override
  String get regions_offline_unavailable_title => 'Can\'t load regions';

  @override
  String get regions_offline_unavailable_body =>
      'Connect to the internet to browse and manage downloadable regions.';

  @override
  String get regions_map_geometry_failed => 'Could not load region outline';

  @override
  String get regions_map_back_label => 'Back to regions';

  @override
  String regions_group_expand_label(String name) {
    return 'Expand $name';
  }

  @override
  String regions_group_collapse_label(String name) {
    return 'Collapse $name';
  }

  @override
  String get offline_title => 'You\'re offline';

  @override
  String get offline_try_again => 'Try again';

  @override
  String get offline_map_body =>
      'Connect to the internet to load the map. Downloaded trails are still available.';

  @override
  String get offline_list_body => 'Connect to the internet to load lists.';

  @override
  String get offline_profile_body =>
      'Connect to the internet to load your full profile.';

  @override
  String get offline_settings_banner =>
      'You\'re offline. Settings are read-only until you reconnect.';

  @override
  String get offline_action_unavailable =>
      'You\'re offline — try again once you\'re back online.';

  @override
  String get offline_categories_body =>
      'Connect to the internet to manage categories.';

  @override
  String get offline_trail_search_body =>
      'Connect to the internet to search for trails. Downloaded trails are still available.';

  @override
  String get selected_location => 'Selected location';

  @override
  String distance_from_your_location(String distance) {
    return '$distance from your location';
  }

  @override
  String get plan_route_from_here => 'Plan route from here';

  @override
  String get recent_searches => 'Recent searches';

  @override
  String get clear_search_history => 'Clear search history';

  @override
  String get clear_search_history_confirm => 'Remove all recent searches?';

  @override
  String get destination => 'Destination';

  @override
  String get show_track => 'Show track';

  @override
  String get block_user => 'Block user';

  @override
  String get unblock_user => 'Unblock user';

  @override
  String block_confirm_title(String acct) {
    return 'Block $acct?';
  }

  @override
  String block_confirm_lead(String acct) {
    return 'Blocking $acct has these effects:';
  }

  @override
  String get block_effect_hidden =>
      'Their trails, lists, summit logs and comments are hidden from you, and their notifications are removed.';

  @override
  String get block_effect_follows =>
      'Follows between you are removed in both directions and are not restored if you unblock.';

  @override
  String get block_effect_shares =>
      'Trail and list shares between you are revoked.';

  @override
  String get block_effect_private =>
      'They are not told, and they can still see your public content.';

  @override
  String get block_cancel => 'Don\'t block user';

  @override
  String get blocking_user => 'Blocking user';

  @override
  String user_blocked(String acct) {
    return 'Blocked $acct. You no longer see their content.';
  }

  @override
  String user_unblocked(String acct) {
    return 'Unblocked $acct.';
  }

  @override
  String get error_blocking_user =>
      'The user could not be blocked. Please try again.';

  @override
  String error_blocking_user_limit(int limit) {
    final intl.NumberFormat limitNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String limitString = limitNumberFormat.format(limit);

    return 'You can block up to $limitString users. Unblock someone before blocking another.';
  }

  @override
  String get error_unblocking_user =>
      'The user could not be unblocked. Please try again.';

  @override
  String get blocked_notice_title => 'You blocked this user';

  @override
  String get blocked_notice_profile =>
      'Their profile, trails and statistics are hidden from you.';

  @override
  String get blocked_notice_list =>
      'This list was created by a user you blocked.';

  @override
  String get blocked_notice_trail =>
      'This trail was created by a user you blocked.';

  @override
  String get show_anyway => 'Show anyway';

  @override
  String get blocked_reveal_bar =>
      'You blocked this user. Some of their content is shown for now. Summit logs and counts are not included.';

  @override
  String get hide_content_again => 'Hide content again';

  @override
  String get blocked_content_loading => 'Loading content';

  @override
  String get error_showing_blocked_content =>
      'The content could not be loaded. Please try again.';

  @override
  String comment_actions_label(String handle) {
    return 'Actions for the comment by $handle';
  }

  @override
  String summit_log_actions_label(String handle) {
    return 'Actions for the summit log by $handle';
  }

  @override
  String get blocked_reveal_unavailable =>
      'This content is no longer available. It may have been deleted, or a share from this user ended when you blocked them.';

  @override
  String get report_trail => 'Report trail';

  @override
  String get report_list => 'Report list';

  @override
  String get report_summit_log => 'Report summit log';

  @override
  String get report_comment => 'Report comment';

  @override
  String get report_profile => 'Report profile';

  @override
  String get report_send => 'Send report';

  @override
  String get report_sending => 'Sending report';

  @override
  String get report_category_label => 'What is wrong?';

  @override
  String get report_category_spam => 'Spam';

  @override
  String get report_category_spam_hint =>
      'Ads, scams, or the same unwanted content posted again and again.';

  @override
  String get report_category_illegal => 'Illegal content';

  @override
  String get report_category_illegal_hint =>
      'Content that breaks the law, such as threats or illegal goods.';

  @override
  String get report_category_harassment => 'Harassment';

  @override
  String get report_category_harassment_hint =>
      'Insults, threats, or abuse aimed at a person or group.';

  @override
  String get report_category_sexual => 'Sexual content';

  @override
  String get report_category_sexual_hint => 'Explicit sexual images or text.';

  @override
  String get report_category_other => 'Other';

  @override
  String get report_category_other_hint =>
      'Something else the admins should know about.';

  @override
  String get report_comment_label => 'Comment';

  @override
  String get report_comment_hint => 'Say what is wrong and where you saw it.';

  @override
  String report_comment_remaining(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n characters left',
      one: '$n character left',
    );
    return '$_temp0';
  }

  @override
  String get report_recipient =>
      'Your report goes to the admins of this server. The author is not told.';

  @override
  String report_forward_label(String host) {
    return 'Also send this report to $host';
  }

  @override
  String report_forward_hint(String host) {
    return 'Your comment goes to the admins of $host without your name.';
  }

  @override
  String report_target_by(String acct) {
    return 'by $acct';
  }

  @override
  String report_target_summit_log(String date) {
    return 'Summit log on $date';
  }

  @override
  String get report_error_category_required => 'Choose what is wrong.';

  @override
  String get report_error_comment_required =>
      'Write a comment so the admins know what is wrong.';

  @override
  String report_error_comment_long(int limit) {
    final intl.NumberFormat limitNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String limitString = limitNumberFormat.format(limit);

    return 'The comment is too long. Use at most $limitString characters.';
  }

  @override
  String get report_error_duplicate =>
      'You already reported this in this category. If something else applies, choose a different category.';

  @override
  String get report_error_rate_limited =>
      'You sent too many reports. Try again later.';

  @override
  String get report_error_unavailable =>
      'This item is no longer available, so it can\'t be reported.';

  @override
  String get report_error_own => 'You can\'t report your own content.';

  @override
  String get report_error_generic =>
      'Your report could not be sent. Please try again.';

  @override
  String get report_sent_title => 'Report sent';

  @override
  String get report_sent_lead =>
      'The admins of this server will review your report.';

  @override
  String get done => 'Done';

  @override
  String get report_image_add => 'Add image';

  @override
  String get report_image_hint => 'Optional. JPEG, PNG or WebP, up to 10 MB.';

  @override
  String get report_image_source_gallery => 'Choose from gallery';

  @override
  String get report_image_source_camera => 'Take photo';

  @override
  String get report_image_preparing => 'Preparing image';

  @override
  String get report_image_remove => 'Remove image';

  @override
  String report_image_remove_label(String name) {
    return 'Remove image $name';
  }

  @override
  String get report_image_camera_unavailable =>
      'No camera is available on this device.';

  @override
  String get report_image_camera_denied =>
      'Camera access is turned off for wanderer. Turn it on in the system settings, or choose an image from the gallery.';

  @override
  String get report_image_failed =>
      'The image could not be loaded. Please try again.';

  @override
  String get report_error_image_type =>
      'This image format is not supported. Use JPEG, PNG or WebP.';

  @override
  String get report_error_image_size =>
      'The image is larger than 10 MB. Choose a smaller one.';

  @override
  String report_sent_block_lead(String acct) {
    return 'You can also block $acct. Blocking has these effects:';
  }

  @override
  String get blocked_users => 'Blocked users';

  @override
  String get blocked_users_description =>
      'You do not see content from users you block. They are not told, and they can still see your public content.';

  @override
  String blocked_on(String date) {
    return 'Blocked on $date';
  }

  @override
  String unblock_user_label(String acct) {
    return 'Unblock user $acct';
  }

  @override
  String get blocked_users_empty => 'You have not blocked anyone';

  @override
  String get blocked_users_empty_hint =>
      'To block someone, open the actions menu on their profile or on anything they posted, and choose Block user.';

  @override
  String get error_loading_blocked_users =>
      'Your blocked users could not be loaded. Try again.';

  @override
  String get error_loading_more_blocked_users =>
      'More users could not be loaded.';

  @override
  String get offline_blocked_users_body =>
      'Connect to the internet to see the users you blocked.';

  @override
  String get content_not_available => 'This content is not available.';

  @override
  String get account_suspended => 'This account is suspended';

  @override
  String get account_suspended_profile_hint =>
      'Its profile, trails and lists are not available.';
}
