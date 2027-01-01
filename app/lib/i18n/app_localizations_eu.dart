// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Basque (`eu`).
class AppLocalizationsEu extends AppLocalizations {
  AppLocalizationsEu([String locale = 'eu']) : super(locale);

  @override
  String get about => 'Honi buruz';

  @override
  String get about_changelog => 'Berriak';

  @override
  String get about_discord_subtitle => 'Komunitatearekin hitz egin';

  @override
  String get about_github_subtitle =>
      'Iturburu kodea, jaulkipenak eta ekarpenak';

  @override
  String get about_license => 'Lizentzia';

  @override
  String get about_licenses => 'Kode irekiko lizentziak';

  @override
  String get about_privacy_policy => 'Pribatutasun politika';

  @override
  String get about_report_bug => 'Programazio errore baten berri ematea';

  @override
  String about_version(String version) {
    return '$version bertsioa';
  }

  @override
  String get appearance => 'Itxura';

  @override
  String get account => 'Kontua';

  @override
  String get account_delete_confirm =>
      'Zure kontua ezabatzera zoaz. Zure ibilbide guztiak ere ezabatu egingo dira. Jarraitu nahi duzu?';

  @override
  String get account_privacy => 'Kontuaren pribatutasuna';

  @override
  String get add_bio => 'Gehitu bio';

  @override
  String get bio_saved_successfully => 'Bio saved successfully';

  @override
  String get add_waypoint => 'Gehitu bidepuntua';

  @override
  String get after => 'Ondoren';

  @override
  String get all => 'Dena';

  @override
  String get altitude => 'Altuera';

  @override
  String get author => 'Egilea';

  @override
  String get average_speed => 'Batazbesteko abiadura';

  @override
  String get background_location_body =>
      'wanderer-ek kokapen-datuak biltzen ditu atzeko planoan, zure ibilbidea grabatzen jarrai dezan pantaila itzalita edo aplikazioa itxita dagoenean. Grabatutako ibilbidea zure gailuan geratzen da, gordetzea erabakitzen duzun arte.\n\nAndroidek sistemaren ezarpenetan bakarrik eskaintzen du aukera hau: ireki Baimenak → Kokapena eta aukeratu \"Baimendu beti\".';

  @override
  String get background_location_confirm => 'Ireki ezarpenak';

  @override
  String get background_location_title => 'Segi grabatzen atzeko planoan';

  @override
  String get basic_info => 'Oinarrizko informazioa';

  @override
  String get before => 'Aurretik';

  @override
  String get by => '-';

  @override
  String get cancel => 'Utzi';

  @override
  String get discard => 'Baztertu';

  @override
  String get discard_trail_confirm =>
      'Baztertu ibilbide hau eta bere aldaketak?';

  @override
  String get discard_trail_changes_confirm =>
      'Discard your changes to this trail?';

  @override
  String get discard_draft_changes_confirm =>
      'Discard your changes? The recording stays in your library as a draft.';

  @override
  String card(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'txartel',
      one: 'txartel',
    );
    return '$_temp0';
  }

  @override
  String get categories => 'Kategoriak';

  @override
  String get category => 'Kategoria';

  @override
  String get change_email => 'Aldatu eposta';

  @override
  String get change_password => 'Aldatu pasahitza';

  @override
  String get clear_all => 'Garbitu dena';

  @override
  String get close => 'Itxi';

  @override
  String comment(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'iruzkin',
      one: 'iruzkin',
    );
    return '$_temp0';
  }

  @override
  String get completed => 'Osatuta';

  @override
  String get completion_status => 'Betetze-egoera';

  @override
  String get confirm_deletion => 'Baieztatu ezabapena';

  @override
  String get couldnt_start_navigation =>
      'Nabigazioa ezin izan da hasi. Konprobatu zure konexioa eta saiatu berriro.';

  @override
  String get location_services_disabled =>
      'Kokapen-zerbitzuak desaktibatuta daude. Mesedez, gaitu GPSa nabigazioa erabiltzeko.';

  @override
  String get location_permission_denied =>
      'Kokapen-baimena behar da nabigatzeko.';

  @override
  String get location_permission_permanently_denied =>
      'Kokapen-baimena betiko ukatuta geratzen da. Mesedez, aktibatu Ezarpenak atalean.';

  @override
  String get location_unavailable =>
      'Ezin izan da zure kokapena zehaztu. Mesedez, saiatu berriro.';

  @override
  String get copy_link => 'Kopiatu Lotura';

  @override
  String get create_waypoint => 'Sortu bidepuntua';

  @override
  String get creation_date => 'Sorrera-data';

  @override
  String get current_password => 'Oraingo pasahitza';

  @override
  String get danger_zone => 'Arrisku-eremua';

  @override
  String get date => 'Data';

  @override
  String get delete => 'Ezabatu';

  @override
  String get not_now => 'Orain ez';

  @override
  String get open => 'Ireki';

  @override
  String get delete_account => 'Ezabako kontua';

  @override
  String get delete_trail_confirm =>
      'Ibilbide hau ezabatu nahi duzu? Akzio hau ezin da atzera bota.';

  @override
  String get delete_blocked_while_uploading =>
      'Ibilbide hau igotzen ari da une honetan. Itxaron igoera amaitu arte, eta saiatu berriro.';

  @override
  String get delete_unsynced_trail_confirm =>
      'Ibilbide hau ezabatu? Oraindik ez da igo, beraz, hau ezin da desegin.';

  @override
  String get delete_needs_connection =>
      'Ibilbide hau jadanik zerbitzarian dago. Internetera konektatu, ezabatzeko.';

  @override
  String get description => 'Deskribapena';

  @override
  String get difficult => 'Zaila';

  @override
  String get difficulty => 'Zailtasuna';

  @override
  String get directions => 'Norabideak';

  @override
  String get distance => 'Distantzia';

  @override
  String get download => 'Deskargatu';

  @override
  String get duration => 'Iraupena';

  @override
  String get easy => 'Erraza';

  @override
  String get edit => 'Editatu';

  @override
  String get edit_needs_connection =>
      'Bidexka honen kopia zerbitzarian editatzen da. Konektatu Internetera editatzeko.';

  @override
  String get edit_waypoint => 'Editatu bidepuntua';

  @override
  String get edited => 'editatuta';

  @override
  String get elevation_gain => 'Irabazitako altitudea';

  @override
  String get elevation_loss => 'Galdutako altitudea';

  @override
  String get elevation_no_terrain_data =>
      'There is no usable terrain data for this track. Nothing was changed.';

  @override
  String get elevation_profile => 'Altuera Profila';

  @override
  String get elevation_update_failed =>
      'The elevation could not be updated. Nothing was changed.';

  @override
  String get elevation_updated => 'Elevation updated';

  @override
  String get email => 'Eposta';

  @override
  String get email_not_unique => 'Posta-elektroniko hau erabilita dago.';

  @override
  String get email_updated => 'Eposta eguneratuta';

  @override
  String get error_deleting_trail => 'Errorea ibilbidea ezabatzean';

  @override
  String get error_reading_file => 'Errorea fitxategia irakurtzean';

  @override
  String get error_saving_settings => 'Errorea ezarpenak gordetzean';

  @override
  String get error_saving_trail => 'Errorea ibilbidea gordetzean';

  @override
  String get error_updating_password => 'Errorea pasahitza eguneratzean';

  @override
  String get explore => 'Arakatu';

  @override
  String get exit_navigation => 'Irten';

  @override
  String get stop_navigation_confirm =>
      'Stop navigation and return to the trail?';

  @override
  String get stop_recording => 'Grabazioa gelditu';

  @override
  String get stop_recording_confirm => 'Grabazioa gelditu?';

  @override
  String get search_this_area => 'Eremu hau bilatu';

  @override
  String get filter_category_deselect_hint =>
      'Press and hold to deselect a category';

  @override
  String get filter_tags => 'Iragazi etiketak';

  @override
  String get filter_trails => 'Iragazi ibilbideak';

  @override
  String get finish => 'Amaiera';

  @override
  String get finish_disabled_hint =>
      'Gehitu gutxienez 2 aingura zure ibilbidea amaitzeko.';

  @override
  String get follow => 'Jarraitu';

  @override
  String get followers => 'Jarraitzaileak';

  @override
  String get following => 'Jarraitutakoak';

  @override
  String get from_photos => 'Argazkietatik';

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
  String get help => 'Laguntza';

  @override
  String get hiking => 'Mendi-ibilaldia';

  @override
  String get home => 'Hasiera';

  @override
  String get icon => 'Ikonoa';

  @override
  String get imperial => 'Inperiala';

  @override
  String get joined => 'Sartu da';

  @override
  String get language => 'Hizkuntza';

  @override
  String get latitude => 'Latitudea';

  @override
  String get like_status => 'Atsegin egoera';

  @override
  String get liked => 'Atseginda';

  @override
  String get likes => 'Atsegiteak';

  @override
  String list(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'zerrenda',
      one: 'zerrenda',
    );
    return '$_temp0';
  }

  @override
  String get location => 'Kokalekua';

  @override
  String get locations => 'Kokalekua';

  @override
  String get center_on_my_location => 'Zentroa nire kokapenean';

  @override
  String get location_tracking_notification_title => 'wanderer';

  @override
  String get location_tracking_notification_text => 'Zure ibilbidea grabatzen';

  @override
  String location_tracking_notification_text_navigating(String trail) {
    return 'Navigating $trail';
  }

  @override
  String get forgot_password => 'Forgot your password?';

  @override
  String get forgot_password_text =>
      'We will send a link to your email address that lets you set a new password.';

  @override
  String get forgot_password_send => 'Send link';

  @override
  String get forgot_password_error =>
      'The email could not be requested. Check your connection and try again.';

  @override
  String get forgot_password_sent_title => 'Check your inbox';

  @override
  String forgot_password_sent_text(String email, String server) {
    return 'If there is an account for $email on $server, you will get an email shortly. Open the link in it to set a new password, then log in here.';
  }

  @override
  String get forgot_password_sent_hint =>
      'Nothing arrived? Check your spam folder. If it is not there either, ask the administrator of your server.';

  @override
  String get forgot_password_other_address => 'Use another address';

  @override
  String get back_to_login => 'Back to login';

  @override
  String get login => 'Hasi saioa';

  @override
  String get logout => 'Irten';

  @override
  String get longitude => 'Longitudea';

  @override
  String get map => 'Mapa';

  @override
  String get metric => 'Metrikoa';

  @override
  String get moderate => 'Erdi-bidekoa';

  @override
  String get my_account => 'Nire kontua';

  @override
  String in_distance(String distance) {
    return 'in $distance';
  }

  @override
  String get name => 'Izena';

  @override
  String get navigate => 'Nabigatu';

  @override
  String get new_password => 'Pasahitz berria';

  @override
  String get new_password_success => 'Pasahitz berria ezarri da';

  @override
  String get new_trail => 'Ibilaldi berria';

  @override
  String get trail_source_planner => 'Open trail planner';

  @override
  String get trail_source_planner_description =>
      'Draw a new route on the map, waypoint by waypoint.';

  @override
  String get trail_source_record => 'Ibilbidea grabatu';

  @override
  String get trail_source_record_description =>
      'Track your live coordinates and log your journey in real-time.';

  @override
  String get trail_source_import => 'Inportatu fitxategia';

  @override
  String get trail_source_import_description =>
      'Upload GPX, KML, KMZ, TCX or FIT files directly from your device storage.';

  @override
  String get trail_source_import_error => 'Could not import file';

  @override
  String get trail_source_offline_import_error =>
      'Only GPX files can be imported offline';

  @override
  String get no_comments_so_far => 'Ez dago iruzkinik';

  @override
  String get no_data => 'Ez dago daturik';

  @override
  String get no_description_for_now => 'Ez dago deskribapenik';

  @override
  String get no_difficulty => 'Not specified';

  @override
  String get no_gps_data_in_image => 'Ez dago GPS daturik irudian';

  @override
  String get no_preference => 'Ez dago lehentasunik';

  @override
  String get no_trails_found => 'No trails found';

  @override
  String get not_completed => 'Ez dago osatuta';

  @override
  String get notifications => 'Jakinarazpenak';

  @override
  String get only_me => 'Ni bakarrik';

  @override
  String get or => 'edo';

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
  String get password => 'Pasahitza';

  @override
  String get password_confirm => 'Berretsi pasahitza';

  @override
  String get passwords_must_match => 'Pasahitzek bat etorri behar dute';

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
  String get photos => 'Argazkiak eta bideoak';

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
  String get privacy => 'Pribatutasuna';

  @override
  String get private => 'Pribatua';

  @override
  String get profile => 'Profila';

  @override
  String get public => 'Publikoa';

  @override
  String get reached_end_of_trail => 'You\'ve reached the end of the trail.';

  @override
  String get register => 'Izena eman';

  @override
  String get reorder_photos_hint => 'Long-press and drag to reorder photos.';

  @override
  String get reset => 'Berrezarri';

  @override
  String get resume => 'Resume';

  @override
  String resume_navigation_prompt(String trail) {
    return 'Resume navigation on $trail?';
  }

  @override
  String get resume_recording_prompt => 'Resume recording?';

  @override
  String route(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'ibilbide',
      one: 'ibilbide',
    );
    return '$_temp0';
  }

  @override
  String get follow_roads => 'Follow roads';

  @override
  String get follow_roads_description =>
      'Snap the recorded path to the nearest roads and trails.';

  @override
  String get follow_roads_saved_description =>
      'Snap the saved track to the nearest roads and trails. Its elevation is replaced with values from the map.';

  @override
  String get recalculate_heights => 'Recalculate heights';

  @override
  String get recalculate_heights_description =>
      'Replace recorded GPS elevation with more accurate values from the map.';

  @override
  String get recalculate_heights_on_upload =>
      'The server replaces the elevation with values from the map when the trail is uploaded.';

  @override
  String get recalculate_heights_follow_roads =>
      'Always on with Follow roads: snapped points have no elevation of their own.';

  @override
  String get trail_saved_elevation_failed =>
      'Trail saved, but the elevation could not be updated.';

  @override
  String get track_transform_failed =>
      'Couldn\'t adjust the track. Check your connection and try again.';

  @override
  String get save => 'Gorde';

  @override
  String get save_track => 'Save track';

  @override
  String get search => 'Search';

  @override
  String get search_for_trails_places => 'Bilatu ibilbideak, zerrendak, tokiak';

  @override
  String get select_date => 'Select date';

  @override
  String get settings => 'Ezarpenak';

  @override
  String get settings_notification_comment_mention =>
      'Norbaitek iruzkin baten aipatu zaitu';

  @override
  String get settings_notification_list_share =>
      'Norbaitek zerrenda bat partekatu du zurekin';

  @override
  String get settings_notification_new_follower =>
      'Jarraitzaile berri bat duzu';

  @override
  String get settings_notification_summit_log_create =>
      'Norbaitek igoeren liburua sortu du zure ibilbidean';

  @override
  String get settings_notification_summit_log_mention =>
      'Norbaitek igoeren liburu baten aipatu zaitu';

  @override
  String get settings_notification_trail_comment =>
      'Norbaitek iruzkina utzi du zure ibilbide baten';

  @override
  String get settings_notification_trail_like =>
      'Norbaiti zure ibilbidea gustatu zaio';

  @override
  String get settings_notification_trail_mention =>
      'Norbaitek ibilbide baten aipatu zaitu';

  @override
  String get settings_notification_trail_share =>
      'Norbaitek ibilbide bat partekatu du zurekin';

  @override
  String get settings_privacy_account_private =>
      'Zuk bakarrik ikusi dezakezu zure profila. Ez da bilaketa-emaitzetan agertuko. Beste erabiltzaileek ezin zaitutzte jarraitu edo ibilbiderik zurekin partekatu. Hala ere. ibilbideak edo zerrendak argitaratu ditzakezu.';

  @override
  String get settings_privacy_account_public =>
      'Edonork ikusi dezake zure profila. Bilaketa-emaitzetan agertuko zara. Beste erabiltzaileek jarraitu zaitzakete eta ibilbideak zurekin partekatu ditzakete.';

  @override
  String get settings_privacy_lists_private =>
      'Zure zerrendak pribatuak dira defektuz. Zuk bakarrik ikusi ditzakezu. Ezarpen hau zerrenda bakoitzean banan-banan aldatu dezakezu.';

  @override
  String get settings_privacy_lists_public =>
      'Zure zerrendak publikoak dira defektuz. Edonork ikusi ditzake. Ezarpen hau zerrenda bakoitzean banan-banana aldatu dezakezu.';

  @override
  String get settings_privacy_trails_private =>
      'Zure ibilbideak pribatuak dira defektuz. Zuk bakarrik ikusi ditzakezu. Ezarpen hau ibilbide bakoitzean banan-banan aldatu dezakezu.';

  @override
  String get settings_privacy_trails_public =>
      'Zure ibilbideak publikoak dira defektuz. Edonork ikusi ditzake. Ezarpen hau ibilbide bakoitzean banan-banana aldatu dezakezu.';

  @override
  String get share => 'Partekatu';

  @override
  String get share_profile => 'Partekatu profila';

  @override
  String get shared => 'Partekatuta';

  @override
  String get shortcut_new_trail => 'New trail';

  @override
  String get show_on_map => 'Erakutsi mapan';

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
  String get slogan => 'Zure ibilbideak. Zure datuak. Zure zerbitzaria.';

  @override
  String get sort => 'Ordenatu';

  @override
  String get speed => 'Abiadura';

  @override
  String get start => 'Hasi';

  @override
  String get subcategories => 'Azpikategoriak';

  @override
  String get summit_book => 'Igoeren liburua';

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
  String get tags => 'Etiketak';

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
      other: 'ibilbide',
      one: 'ibilbide',
    );
    return '$_temp0';
  }

  @override
  String get trail_saved_successfully => 'Ibilbidea ondo gorde da';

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
  String get units => 'Unitateak';

  @override
  String get update_elevation_with_terrain_data =>
      'Update elevation with terrain data';

  @override
  String get users => 'Erabiltzaileak';

  @override
  String get username => 'Erabiltzaile-izena';

  @override
  String get username_not_unique =>
      'Erabiltzaile-izen hau dagoeneko hartuta dago. Mesedez, saiatu beste bat.';

  @override
  String get visibilty_status => 'Ikuspen-egoera';

  @override
  String get web => 'App and web';

  @override
  String waypoints(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'bidepuntu',
      one: 'bidepuntu',
    );
    return '$_temp0';
  }

  @override
  String get welcome_to => 'Ongi etorri';

  @override
  String get wrong_username_or_password =>
      'Erabiltzaile izena edo pasahitza okerrak dira';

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
  String get open_in_new_tab => 'Ireki fitxa berrian';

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
  String get reverse_direction => 'Alderantzikatu norabidea';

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
  String get timeline => 'Timeline';

  @override
  String get today => 'Today';

  @override
  String get yesterday => 'Yesterday';

  @override
  String get timeline_shared_trail => 'shared a trail';

  @override
  String get timeline_created_list => 'created a list';

  @override
  String get timeline_logged_summit => 'logged a summit';

  @override
  String timeline_list_more(int count) {
    return '$count more';
  }

  @override
  String get timeline_end => 'You\'re all caught up.';

  @override
  String get timeline_load_more_failed => 'More posts could not be loaded.';

  @override
  String get profile_about => 'About';

  @override
  String get profile_feed_empty_own => 'Ez duzu ekintzarik oraindik.';

  @override
  String profile_feed_empty_other(String username) {
    return '$username erabiltzaileak ez du ekintzarik oraindik.';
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
  String get search_library => 'Search library…';

  @override
  String language_and_units(String language, String units) {
    return '$language & $units';
  }

  @override
  String get edit_route => 'Editatu ibilbidea';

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
  String get mention_someone => 'Mention someone';

  @override
  String get ordered_list => 'Ordered list';

  @override
  String get blockquote => 'Blockquote';

  @override
  String library_drafts(int n) {
    return 'Drafts ($n)';
  }

  @override
  String get library_empty_drafts_search_body => 'Try a different search term.';

  @override
  String get library_downloads => 'Downloaded';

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
  String get add_comment => 'Add a comment';

  @override
  String get edit_comment => 'Edit comment';

  @override
  String get post_comment => 'Post';

  @override
  String get delete_comment_confirm =>
      'Delete this comment? This can\'t be undone.';

  @override
  String get discard_comment_confirm => 'Discard your comment?';

  @override
  String get error_saving_comment =>
      'Your comment could not be saved. Try again.';

  @override
  String get error_deleting_comment => 'Error deleting comment';

  @override
  String get comment_placeholder => 'Write a comment…';

  @override
  String get create => 'Create';

  @override
  String get new_list => 'New List';

  @override
  String get edit_list => 'Edit List';

  @override
  String get create_list => 'Create list';

  @override
  String get create_list_description =>
      'Group trails into a collection, like a multi-day trek or your local favorites.';

  @override
  String get list_image_add => 'Add image';

  @override
  String get list_image_change => 'Change image';

  @override
  String get list_image_remove => 'Remove image';

  @override
  String get list_image_too_large =>
      'This image is too large. Choose one below 5 MB.';

  @override
  String get list_add_trails => 'Add trails';

  @override
  String get list_reorder_trails_hint =>
      'Long-press and drag to reorder trails.';

  @override
  String get manage_lists => 'Manage lists';

  @override
  String get no_own_lists => 'You have no lists yet';

  @override
  String get list_no_trails => 'This list has no trails yet.';

  @override
  String list_hidden_trails(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'This list also holds $count trails you can\'t see. They stay in the list.',
      one: 'This list also holds 1 trail you can\'t see. It stays in the list.',
    );
    return '$_temp0';
  }

  @override
  String get search_trails => 'Search trails…';

  @override
  String get your_trails => 'Your trails';

  @override
  String get public_federation_hint =>
      'Public content is also sent to your followers on other servers. Setting it back to private does not remove those copies. Only deleting it does.';

  @override
  String get private_federation_hint =>
      'Copies already sent to other servers stay there. Only deleting removes them.';

  @override
  String list_private_trails_confirm(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'This list is public, but $count of your trails in it are private. Others won\'t see those trails unless you make them public too.',
      one: 'This list is public, but 1 of your trails in it is private. Others won\'t see that trail unless you make it public too.',
    );
    return '$_temp0';
  }

  @override
  String get keep_private => 'Keep private';

  @override
  String get make_public => 'Make public';

  @override
  String get list_saved_successfully => 'List saved successfully';

  @override
  String get error_saving_list => 'Error saving list';

  @override
  String get error_loading_list => 'The list could not be loaded.';

  @override
  String get error_deleting_list => 'Error deleting list';

  @override
  String get delete_list_confirm =>
      'Do you really want to delete this list? The trails in the list will still be available.';

  @override
  String get discard_list_confirm => 'Discard your changes to this list?';

  @override
  String get no_notifications => 'No notifications';

  @override
  String get mark_all_as_read => 'Mark all as read';

  @override
  String get notification_unread => 'Unread';

  @override
  String get error_marking_notifications =>
      'Not all notifications could be marked as read.';

  @override
  String get offline_notifications_body =>
      'Your notifications will show up here once you are back online.';

  @override
  String notification_trail_share(String user) {
    return '$user shared a trail with you';
  }

  @override
  String notification_list_share(String user) {
    return '$user shared a list with you';
  }

  @override
  String get notification_new_follower => 'You have a new follower';

  @override
  String notification_trail_comment(String user, String trail) {
    return '$user left a comment on your trail \"$trail\"';
  }

  @override
  String notification_trail_like(String user, String trail) {
    return '$user liked your trail \"$trail\"';
  }

  @override
  String notification_summit_log_create(String user, String trail) {
    return '$user created a summit log on your trail \"$trail\"';
  }

  @override
  String notification_comment_mention(String user) {
    return '$user mentioned you in a comment';
  }

  @override
  String notification_trail_mention(String user) {
    return '$user mentioned you in a trail';
  }

  @override
  String notification_summit_log_mention(String user) {
    return '$user mentioned you in a summit log';
  }

  @override
  String notification_unknown(String user) {
    return 'New notification from $user';
  }

  @override
  String get share_trail => 'Share trail';

  @override
  String get share_list => 'Share list';

  @override
  String get share_search_hint => 'Name or @user@server';

  @override
  String get share_nobody_found => 'Nobody else found';

  @override
  String get shared_with => 'Shared with';

  @override
  String get not_shared => 'Not shared with anyone';

  @override
  String get can_view => 'Can view';

  @override
  String get can_edit => 'Can edit';

  @override
  String get share_remote_view_only => 'People on other servers can only view.';

  @override
  String get share_trail_must_be_public =>
      'A trail must be public to be shared with people on other servers.';

  @override
  String get share_list_must_be_public =>
      'A list must be public to be shared with people on other servers.';

  @override
  String get share_list_info =>
      'Sharing a list also shares your private trails in it with people on your server. People on other servers only see public trails.';

  @override
  String stop_sharing_confirm(String user) {
    return 'Stop sharing with $user?';
  }

  @override
  String get stop_sharing_list_note =>
      'Trails that were shared along with the list stay shared.';

  @override
  String get public_access => 'Public access';

  @override
  String get link_access_limited => 'Limited';

  @override
  String get link_access_limited_description =>
      'Only people with access can open the link';

  @override
  String get link_access_everyone => 'Everyone with the link';

  @override
  String get link_access_everyone_description =>
      'Anyone on the internet who has the link can see this trail';

  @override
  String get share_public_hint => 'This is public: everyone can open the link.';

  @override
  String get share_list_private_hint =>
      'Only people with access can open the link.';

  @override
  String get link_copied => 'Link copied';

  @override
  String get error_sharing => 'The change could not be saved.';

  @override
  String get error_loading_shares => 'Could not load who this is shared with.';

  @override
  String get error_sharing_list_trails =>
      'The list is shared, but not all of your private trails in it.';

  @override
  String share_new_trails_confirm(int count, String names) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$names can open this list, but not the $count private trails you are adding. Share the trails as well?',
      one:
          '$names can open this list, but not the private trail you are adding. Share the trail as well?',
    );
    return '$_temp0';
  }

  @override
  String get dont_share => 'Don\'t share';

  @override
  String get error_sharing_trails =>
      'The list was saved, but the trails could not be shared.';

  @override
  String shared_by_view(String user) {
    return 'Shared by $user. You can view it.';
  }

  @override
  String shared_by_edit(String user) {
    return 'Shared by $user. You can edit it.';
  }

  @override
  String get export => 'Export';

  @override
  String get export_trail => 'Export trail';

  @override
  String get export_format => 'File format';

  @override
  String get export_include => 'Include';

  @override
  String get export_zip_hint =>
      'With photos or the summit book you get a ZIP file.';

  @override
  String get needs_connection => 'Needs a connection';

  @override
  String get export_saved => 'Trail exported';

  @override
  String get error_exporting_trail => 'The trail could not be exported.';

  @override
  String get select_all => 'Select all';

  @override
  String get deselect_all => 'Deselect all';

  @override
  String selected_of_total(int selected, int total) {
    return '$selected of $total selected';
  }

  @override
  String get take_photo => 'Take a photo';

  @override
  String get photo_waypoint_failed => 'The photo could not be added.';

  @override
  String get camera_unavailable =>
      'The camera could not be opened. Check the camera permission in the settings.';

  @override
  String exit_deletes_photos(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Exiting without saving deletes the $count photos you took.',
      one: 'Exiting without saving deletes the photo you took.',
    );
    return '$_temp0';
  }

  @override
  String get navigation => 'Navigation';

  @override
  String get off_route_title => 'You\'ve left the trail';

  @override
  String off_route_distance(String distance) {
    return 'The trail is $distance away';
  }

  @override
  String get off_route_alert => 'Off-route alert';

  @override
  String get off_route_alert_description =>
      'Vibrates and shows a message when you leave the trail while navigating.';

  @override
  String get arrival_alert => 'Arrival alert';

  @override
  String get arrival_alert_description =>
      'Vibrates and shows a message when you reach the end of the trail while navigating.';

  @override
  String get distance_to_end => 'To the end';

  @override
  String get maneuver_start => 'Follow the trail';

  @override
  String get maneuver_straight => 'Continue straight ahead';

  @override
  String get maneuver_slight_right => 'Turn slightly right';

  @override
  String get maneuver_right => 'Turn right';

  @override
  String get maneuver_sharp_right => 'Turn sharp right';

  @override
  String get maneuver_u_turn => 'Turn around';

  @override
  String get maneuver_sharp_left => 'Turn sharp left';

  @override
  String get maneuver_left => 'Turn left';

  @override
  String get maneuver_slight_left => 'Turn slightly left';

  @override
  String get maneuver_ramp_right => 'Take the ramp on the right';

  @override
  String get maneuver_ramp_left => 'Take the ramp on the left';

  @override
  String get maneuver_exit_right => 'Take the exit on the right';

  @override
  String get maneuver_exit_left => 'Take the exit on the left';

  @override
  String get maneuver_keep_right => 'Keep right';

  @override
  String get maneuver_keep_left => 'Keep left';

  @override
  String get maneuver_enter_roundabout => 'Enter the roundabout';

  @override
  String get maneuver_exit_roundabout => 'Leave the roundabout';

  @override
  String get maneuver_ferry => 'Take the ferry';

  @override
  String get maneuver_leave_ferry => 'Leave the ferry';

  @override
  String get maneuver_merge_right => 'Merge right';

  @override
  String get maneuver_merge_left => 'Merge left';

  @override
  String get turn_cues => 'Turn cues';

  @override
  String get turn_cues_description =>
      'Vibrates and shows a message shortly before a turn while navigating.';

  @override
  String turn_cue_then(String distance, String instruction) {
    return 'Then, after $distance: $instruction';
  }

  @override
  String spoken_turn_meters(int count, String instruction) {
    return 'In $count metres: $instruction';
  }

  @override
  String spoken_turn_feet(int count, String instruction) {
    return 'In $count feet: $instruction';
  }

  @override
  String spoken_then_meters(int count, String instruction) {
    return 'Then, after $count metres: $instruction';
  }

  @override
  String spoken_then_feet(int count, String instruction) {
    return 'Then, after $count feet: $instruction';
  }

  @override
  String get spoken_instructions => 'Spoken instructions';

  @override
  String get spoken_instructions_description =>
      'Says each turn aloud while navigating, and tells you when you leave the trail. Other audio gets quieter meanwhile.';

  @override
  String get spoken_instructions_no_voice =>
      'Your phone has no offline voice for the instructions. It vibrates or shows a message instead.';

  @override
  String get mute_voice => 'Mute the voice';

  @override
  String get unmute_voice => 'Unmute the voice';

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
  String get spoken_start => 'Let\'s go';

  @override
  String get spoken_arrival => 'Trail completed';
}
