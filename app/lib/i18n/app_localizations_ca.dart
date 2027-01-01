// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Catalan Valencian (`ca`).
class AppLocalizationsCa extends AppLocalizations {
  AppLocalizationsCa([String locale = 'ca']) : super(locale);

  @override
  String get about => 'Quant a';

  @override
  String get about_changelog => 'Novetats';

  @override
  String get about_discord_subtitle => 'Xateja amb la comunitat';

  @override
  String get about_github_subtitle => 'Codi font, incidències i contribucions';

  @override
  String get about_license => 'Llicència';

  @override
  String get about_licenses => 'Llicències de codi obert';

  @override
  String get about_privacy_policy => 'Política de privadesa';

  @override
  String get about_report_bug => 'Informa d\'un error';

  @override
  String about_version(String version) {
    return 'Versió $version';
  }

  @override
  String get appearance => 'Aparença';

  @override
  String get account => 'Compte';

  @override
  String get account_delete_confirm =>
      'Esteu a punt d\'eliminar el vostre compte. També s\'eliminaran tots els vostres senders. Voleu continuar?';

  @override
  String get account_privacy => 'Privadesa del compte';

  @override
  String get add_bio => 'Afegeix biografia';

  @override
  String get bio_saved_successfully => 'Bio saved successfully';

  @override
  String get add_waypoint => 'Afegeix punt de ruta';

  @override
  String get after => 'Després de';

  @override
  String get all => 'Tot';

  @override
  String get altitude => 'Altitud';

  @override
  String get author => 'Autor';

  @override
  String get average_speed => 'Velocitat mitjana';

  @override
  String get background_location_body =>
      'wanderer recull dades d\'ubicació en segon pla perquè el teu sender es continuï enregistrant quan la pantalla està apagada o l\'aplicació està tancada. El traçat enregistrat es queda al teu dispositiu fins que decideixis desar el sender.\n\nAndroid només ofereix aquesta opció a la configuració del sistema: obre Permisos → Ubicació i tria «Permet-ho sempre».';

  @override
  String get background_location_confirm => 'Obre la configuració';

  @override
  String get background_location_title => 'Continua enregistrant en segon pla';

  @override
  String get basic_info => 'Informació bàsica';

  @override
  String get before => 'Abans de';

  @override
  String get by => 'per';

  @override
  String get cancel => 'Cancel·la';

  @override
  String get discard => 'Descarta';

  @override
  String get discard_trail_confirm =>
      'Voleu descartar aquest sender i els seus canvis?';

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
      other: 'Targetes',
      one: 'Targeta',
    );
    return '$_temp0';
  }

  @override
  String get categories => 'Categories';

  @override
  String get category => 'Categoria';

  @override
  String get change_email => 'Canvia el correu electrònic';

  @override
  String get change_password => 'Canvia la contrasenya';

  @override
  String get clear_all => 'Esborra-ho tot';

  @override
  String get close => 'Tanca';

  @override
  String comment(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Comentaris',
      one: 'Comentari',
    );
    return '$_temp0';
  }

  @override
  String get completed => 'Completat';

  @override
  String get completion_status => 'Estat de finalització';

  @override
  String get confirm_deletion => 'Confirma l\'eliminació';

  @override
  String get couldnt_start_navigation =>
      'No s\'ha pogut iniciar la navegació. Comprova la connexió i torna-ho a provar.';

  @override
  String get location_services_disabled =>
      'Els serveis d\'ubicació estan desactivats. Activa el GPS per utilitzar la navegació.';

  @override
  String get location_permission_denied =>
      'Cal el permís d\'ubicació per a la navegació.';

  @override
  String get location_permission_permanently_denied =>
      'El permís d\'ubicació està denegat permanentment. Activa\'l a la configuració.';

  @override
  String get location_unavailable =>
      'No s\'ha pogut determinar la teva ubicació. Torna-ho a provar.';

  @override
  String get copy_link => 'Copia l\'enllaç';

  @override
  String get create_waypoint => 'Crea un punt de ruta';

  @override
  String get creation_date => 'Data de creació';

  @override
  String get current_password => 'Contrasenya actual';

  @override
  String get danger_zone => 'Zona de perill';

  @override
  String get date => 'Data';

  @override
  String get delete => 'Elimina';

  @override
  String get not_now => 'Ara no';

  @override
  String get open => 'Obre';

  @override
  String get delete_account => 'Elimina el compte';

  @override
  String get delete_trail_confirm =>
      'Segur que voleu eliminar aquest sender? Aquesta acció no es pot desfer.';

  @override
  String get delete_blocked_while_uploading =>
      'Aquest sender s\'està carregant ara mateix. Espera que acabi la pujada i torna-ho a provar.';

  @override
  String get delete_unsynced_trail_confirm =>
      'Voleu eliminar aquest sender? Encara no s\'ha pujat, així que això no es pot desfer.';

  @override
  String get delete_needs_connection =>
      'Aquest sender ja és al servidor. Connecteu-vos a internet per eliminar-lo.';

  @override
  String get description => 'Descripció';

  @override
  String get difficult => 'Difícil';

  @override
  String get difficulty => 'Dificultat';

  @override
  String get directions => 'Indicacions';

  @override
  String get distance => 'Distància';

  @override
  String get download => 'Baixa';

  @override
  String get duration => 'Durada';

  @override
  String get easy => 'Fàcil';

  @override
  String get edit => 'Edita';

  @override
  String get edit_needs_connection =>
      'L\'edició funciona sobre la còpia del sender que hi ha al servidor. Connecteu-vos a internet per editar-lo.';

  @override
  String get edit_waypoint => 'Edita el punt de ruta';

  @override
  String get edited => 'editat';

  @override
  String get elevation_gain => 'Desnivell positiu';

  @override
  String get elevation_loss => 'Desnivell negatiu';

  @override
  String get elevation_no_terrain_data =>
      'There is no usable terrain data for this track. Nothing was changed.';

  @override
  String get elevation_profile => 'Perfil d\'elevació';

  @override
  String get elevation_update_failed =>
      'The elevation could not be updated. Nothing was changed.';

  @override
  String get elevation_updated => 'Elevation updated';

  @override
  String get email => 'Correu electrònic';

  @override
  String get email_not_unique =>
      'Aquesta adreça de correu electrònic ja està en ús.';

  @override
  String get email_updated => 'Correu electrònic actualitzat';

  @override
  String get error_deleting_trail => 'Error en eliminar el sender';

  @override
  String get error_reading_file => 'Error en llegir el fitxer';

  @override
  String get error_saving_settings => 'Error en desar la configuració';

  @override
  String get error_saving_trail => 'Error en desar el sender';

  @override
  String get error_updating_password => 'Error en actualitzar la contrasenya';

  @override
  String get explore => 'Explora';

  @override
  String get exit_navigation => 'Surt';

  @override
  String get stop_navigation_confirm =>
      'Voleu aturar la navegació i tornar al sender?';

  @override
  String get stop_recording => 'Atura l\'enregistrament';

  @override
  String get stop_recording_confirm => 'Voleu aturar l\'enregistrament?';

  @override
  String get search_this_area => 'Cerca en aquesta zona';

  @override
  String get filter_category_deselect_hint =>
      'Manteniu premut per desseleccionar una categoria';

  @override
  String get filter_tags => 'Filtra les etiquetes';

  @override
  String get filter_trails => 'Filtra els senders';

  @override
  String get finish => 'Final';

  @override
  String get finish_disabled_hint =>
      'Afegeix com a mínim 2 àncores per acabar la ruta.';

  @override
  String get follow => 'Segueix';

  @override
  String get followers => 'Seguidors';

  @override
  String get following => 'Seguint';

  @override
  String get from_photos => 'Des de fotos';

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
  String get help => 'Ajuda';

  @override
  String get hiking => 'Senderisme';

  @override
  String get home => 'Inici';

  @override
  String get icon => 'Icona';

  @override
  String get imperial => 'Imperial';

  @override
  String get joined => 'Es va unir';

  @override
  String get language => 'Idioma';

  @override
  String get latitude => 'Latitud';

  @override
  String get like_status => 'Estat del m\'agrada';

  @override
  String get liked => 'Agradat';

  @override
  String get likes => 'M\'agrada';

  @override
  String list(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Llistes',
      one: 'Llista',
    );
    return '$_temp0';
  }

  @override
  String get location => 'Ubicació';

  @override
  String get locations => 'Ubicacions';

  @override
  String get center_on_my_location => 'Centra a la meva ubicació';

  @override
  String get location_tracking_notification_title => 'wanderer';

  @override
  String get location_tracking_notification_text =>
      'S\'està enregistrant el teu sender';

  @override
  String location_tracking_notification_text_navigating(String trail) {
    return 'Navegant per $trail';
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
  String get login => 'Inicia sessió';

  @override
  String get logout => 'Tanca la sessió';

  @override
  String get longitude => 'Longitud';

  @override
  String get map => 'Mapa';

  @override
  String get metric => 'Mètric';

  @override
  String get moderate => 'Moderat';

  @override
  String get my_account => 'El meu compte';

  @override
  String in_distance(String distance) {
    return 'en $distance';
  }

  @override
  String get name => 'Nom';

  @override
  String get navigate => 'Navega';

  @override
  String get new_password => 'Contrasenya nova';

  @override
  String get new_password_success => 'S\'ha establert la contrasenya nova';

  @override
  String get new_trail => 'Sender nou';

  @override
  String get trail_source_planner => 'Obre el planificador de rutes';

  @override
  String get trail_source_planner_description =>
      'Dibuixa una ruta nova al mapa, punt de ruta a punt de ruta.';

  @override
  String get trail_source_record => 'Enregistra un sender';

  @override
  String get trail_source_record_description =>
      'Segueix les teves coordenades en directe i registra el teu recorregut en temps real.';

  @override
  String get trail_source_import => 'Importa un fitxer';

  @override
  String get trail_source_import_description =>
      'Puja fitxers GPX, KML, KMZ, TCX o FIT directament des de l\'emmagatzematge del teu dispositiu.';

  @override
  String get trail_source_import_error => 'No s\'ha pogut importar el fitxer';

  @override
  String get trail_source_offline_import_error =>
      'Només es poden importar fitxers GPX sense connexió';

  @override
  String get no_comments_so_far => 'Encara no hi ha comentaris';

  @override
  String get no_data => 'Sense dades';

  @override
  String get no_description_for_now => 'Encara no hi ha descripció';

  @override
  String get no_difficulty => 'Not specified';

  @override
  String get no_gps_data_in_image =>
      'No s\'han trobat dades GPS en aquesta foto.';

  @override
  String get no_preference => 'Sense preferència';

  @override
  String get no_trails_found => 'No s\'ha trobat cap sender';

  @override
  String get not_completed => 'No completat';

  @override
  String get notifications => 'Notificacions';

  @override
  String get only_me => 'Només jo';

  @override
  String get or => 'o';

  @override
  String get own_trails_empty_body =>
      'Els senders que enregistris o desis sense connexió apareixeran aquí, i es pujaran automàticament quan tornis a estar en línia.';

  @override
  String get own_trails_empty_title => 'Encara no hi ha res desat';

  @override
  String get own_trails_offline_banner =>
      'Sense connexió: només es mostren els senders d\'aquest dispositiu.';

  @override
  String get trails_on_device => 'Senders (al dispositiu)';

  @override
  String get pause => 'Pausa';

  @override
  String get password => 'Contrasenya';

  @override
  String get password_confirm => 'Confirma la contrasenya';

  @override
  String get passwords_must_match => 'Les contrasenyes han de coincidir';

  @override
  String photo_copy_failed_toast(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Sender desat, però $count fotos no s\'han pogut desar.',
      one: 'Sender desat, però 1 foto no s\'ha pogut desar.',
    );
    return '$_temp0';
  }

  @override
  String get photos => 'Fotos i vídeos';

  @override
  String photos_skipped_no_gps(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count fotos omeses: no tenen dades GPS',
      one: '1 foto omesa: no té dades GPS',
    );
    return '$_temp0';
  }

  @override
  String get privacy => 'Privadesa';

  @override
  String get private => 'Privat';

  @override
  String get profile => 'Perfil';

  @override
  String get public => 'Públic';

  @override
  String get reached_end_of_trail => 'Has arribat al final del sender.';

  @override
  String get register => 'Registra\'t';

  @override
  String get reorder_photos_hint =>
      'Mantén premut i arrossega per reordenar les fotos.';

  @override
  String get reset => 'Restableix';

  @override
  String get resume => 'Reprèn';

  @override
  String resume_navigation_prompt(String trail) {
    return 'Voleu reprendre la navegació a $trail?';
  }

  @override
  String get resume_recording_prompt => 'Voleu reprendre l\'enregistrament?';

  @override
  String route(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Rutes',
      one: 'Ruta',
    );
    return '$_temp0';
  }

  @override
  String get follow_roads => 'Segueix les carreteres';

  @override
  String get follow_roads_description =>
      'Ajusta el traçat enregistrat a les carreteres i camins més propers.';

  @override
  String get follow_roads_saved_description =>
      'Snap the saved track to the nearest roads and trails. Its elevation is replaced with values from the map.';

  @override
  String get recalculate_heights => 'Recalcula les altituds';

  @override
  String get recalculate_heights_description =>
      'Substitueix l\'elevació enregistrada pel GPS per valors més precisos del mapa.';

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
      'No s\'ha pogut ajustar la ruta. Comproveu la connexió i torneu-ho a provar.';

  @override
  String get save => 'Desa';

  @override
  String get save_track => 'Desa el traçat';

  @override
  String get search => 'Cerca';

  @override
  String get search_for_trails_places => 'Cerca senders, llistes, llocs';

  @override
  String get select_date => 'Selecciona una data';

  @override
  String get settings => 'Configuració';

  @override
  String get settings_notification_comment_mention =>
      'Algú t\'ha mencionat en un comentari';

  @override
  String get settings_notification_list_share =>
      'Algú ha compartit una llista amb tu';

  @override
  String get settings_notification_new_follower => 'Tens un seguidor nou';

  @override
  String get settings_notification_summit_log_create =>
      'Algú ha creat un llibre de cims al teu sender';

  @override
  String get settings_notification_summit_log_mention =>
      'Algú t\'ha mencionat en un llibre de cims';

  @override
  String get settings_notification_trail_comment =>
      'Algú ha deixat un comentari al teu sender';

  @override
  String get settings_notification_trail_like =>
      'A algú li agrada el teu sender';

  @override
  String get settings_notification_trail_mention =>
      'Algú t\'ha mencionat en un sender';

  @override
  String get settings_notification_trail_share =>
      'Algú ha compartit un sender amb tu';

  @override
  String get settings_privacy_account_private =>
      'Només tu pots veure el teu perfil. No apareixeràs als resultats de cerca. Els altres usuaris no et poden seguir ni compartir senders amb tu. Encara pots publicar senders o llistes.';

  @override
  String get settings_privacy_account_public =>
      'Tothom pot veure el teu perfil. Apareixes als resultats de cerca. Els altres usuaris et poden seguir i compartir senders amb tu.';

  @override
  String get settings_privacy_lists_private =>
      'Les teves llistes són privades per defecte. Ningú excepte tu no les podrà veure. Pots canviar aquesta configuració en qualsevol moment per a llistes individuals.';

  @override
  String get settings_privacy_lists_public =>
      'Les teves llistes són públiques per defecte. Tothom les podrà veure. Pots canviar aquesta configuració en qualsevol moment per a llistes individuals.';

  @override
  String get settings_privacy_trails_private =>
      'Els teus senders són privats per defecte. Ningú excepte tu no els podrà veure. Pots canviar aquesta configuració en qualsevol moment per a senders individuals.';

  @override
  String get settings_privacy_trails_public =>
      'Els teus senders són públics per defecte. Tothom els podrà veure. Pots canviar aquesta configuració en qualsevol moment per a senders individuals.';

  @override
  String get share => 'Comparteix';

  @override
  String get share_profile => 'Comparteix el perfil';

  @override
  String get shared => 'Compartit';

  @override
  String get shortcut_new_trail => 'Nova ruta';

  @override
  String get show_on_map => 'Mostra al mapa';

  @override
  String signout_unsynced_warning(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Tens $count senders que encara no s\'han pujat. Tancar la sessió no els eliminarà — seran aquí quan tornis a iniciar sessió —, però no es pujaran fins llavors.',
      one: 'Tens 1 sender que encara no s\'ha pujat. Tancar la sessió no l\'eliminarà — serà aquí quan tornis a iniciar sessió —, però no es pujarà fins llavors.',
    );
    return '$_temp0';
  }

  @override
  String get slogan => 'Els teus senders. Les teves dades. El teu servidor.';

  @override
  String get sort => 'Ordena';

  @override
  String get speed => 'Velocitat';

  @override
  String get start => 'Inici';

  @override
  String get subcategories => 'Subcategories';

  @override
  String get summit_book => 'Llibre de cims';

  @override
  String get sync_discard_draft_confirm =>
      'Voleu eliminar aquest enregistrament? No s\'ha pujat enlloc.';

  @override
  String get sync_draft => 'Esborrany';

  @override
  String get sync_failed => 'La pujada ha fallat · Toca per tornar-ho a provar';

  @override
  String get sync_pending => 'Pendent de pujar';

  @override
  String get sync_section_failed_body =>
      'La pujada no s\'ha completat. Torna-ho a provar.';

  @override
  String get sync_section_pending_online_body =>
      'Es pujarà automàticament d\'aquí a un moment.';

  @override
  String get sync_section_uploading_body =>
      'S\'està enviant aquest sender al teu servidor.';

  @override
  String get sync_section_draft_body =>
      'Aquest enregistrament només és en aquest dispositiu.';

  @override
  String get sync_section_draft_title => 'Encara no s\'ha pujat';

  @override
  String get sync_section_failed_title => 'La pujada ha fallat';

  @override
  String get sync_section_pending_offline_body =>
      'Es pujarà quan tornis a estar en línia';

  @override
  String get sync_section_retry => 'Torna-ho a provar';

  @override
  String get sync_section_upload => 'Puja';

  @override
  String get sync_section_upload_now => 'Puja-ho ara';

  @override
  String get sync_uploading => 'S\'està pujant…';

  @override
  String get tags => 'Etiquetes';

  @override
  String get theme_dark => 'Fosc';

  @override
  String get theme_light => 'Clar';

  @override
  String get theme_system => 'Segueix el sistema';

  @override
  String get time_in_motion => 'Temps en moviment';

  @override
  String trail(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Senders',
      one: 'Sender',
    );
    return '$_temp0';
  }

  @override
  String get trail_saved_successfully => 'Sender desat correctament';

  @override
  String get trail_not_on_this_device =>
      'Aquest sender ja no és en aquest dispositiu.';

  @override
  String get trail_uploaded_reopen_to_edit =>
      'Aquest sender s\'ha acabat de pujar. Torna\'l a obrir des dels teus senders per continuar editant-lo.';

  @override
  String get some_waypoints_failed_to_save =>
      'Sender desat, però alguns punts de ruta no s\'han pogut desar';

  @override
  String get units => 'Unitats';

  @override
  String get update_elevation_with_terrain_data =>
      'Update elevation with terrain data';

  @override
  String get users => 'Usuaris';

  @override
  String get username => 'Nom d\'usuari';

  @override
  String get username_not_unique =>
      'Aquest nom d\'usuari ja està en ús. Prova\'n un altre.';

  @override
  String get visibilty_status => 'Estat de visibilitat';

  @override
  String get web => 'App and web';

  @override
  String waypoints(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Punts de ruta',
      one: 'Punt de ruta',
    );
    return '$_temp0';
  }

  @override
  String get welcome_to => 'Benvingut a';

  @override
  String get wrong_username_or_password =>
      'Nom d\'usuari o contrasenya incorrectes';

  @override
  String get oauth_provider_unavailable =>
      'Aquest servidor ja no ofereix aquesta opció d\'inici de sessió.';

  @override
  String get oauth_login_rate_limited =>
      'Massa intents d\'inici de sessió des de la vostra xarxa. Torneu-ho a provar d\'aquí a un minut.';

  @override
  String oauth_login_rate_limited_seconds(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: '$seconds segons',
      one: '1 segon',
    );
    return 'Massa intents d\'inici de sessió des de la vostra xarxa. Torneu-ho a provar d\'aquí a $_temp0.';
  }

  @override
  String get oauth_login_server_unavailable =>
      'El servidor no està disponible temporalment. Torneu a iniciar la sessió més tard.';

  @override
  String get oauth_login_rejected =>
      'El servidor no ha pogut iniciar aquesta sessió. Torneu-ho a intentar i actualitzeu l\'aplicació si continua fallant.';

  @override
  String get server_incompatible_title => 'Servidor no compatible';

  @override
  String get server_incompatible =>
      'Aquest servidor executa una versió de wanderer que l\'aplicació no admet. Iniciar sessió serà possible un cop s\'actualitzi.';

  @override
  String server_incompatible_version(String version) {
    return 'Versió del servidor: $version';
  }

  @override
  String get server_incompatible_docs => 'Com actualitzar el servidor';

  @override
  String get you_have_arrived => 'Has arribat';

  @override
  String get settings_categories_confirm_disable_title =>
      'Voleu amagar aquesta categoria?';

  @override
  String get settings_categories_confirm_disable_subcategory_title =>
      'Voleu amagar aquesta subcategoria?';

  @override
  String settings_categories_confirm_disable_body(int count) {
    return '$count dels teus senders utilitzen aquesta categoria. Continuaran publicats, però aquest filtre quedarà amagat.';
  }

  @override
  String get settings_categories_confirm_view_trails => 'Mostra els senders';

  @override
  String get settings_categories_confirm_disable_confirm =>
      'Desactiva-ho de totes maneres';

  @override
  String get settings_categories_empty_title => 'Sense subcategories';

  @override
  String get settings_categories_empty_body =>
      'Aquesta categoria no té subcategories per configurar.';

  @override
  String get settings_categories_reorder_hint =>
      'Les categories controlen quins tipus de senders veus i en quin ordre. Desactiva\'n una per amagar-la com a filtre: els teus senders continuaran publicats, simplement no apareixeran sota aquesta categoria. Toca una categoria per gestionar-ne les subcategories individualment.\n\nPer canviar l\'ordre, mantén premuda una fila i arrossega-la a una posició nova. L\'ordre que estableixis aquí es reflecteix a tots els llocs on es mostren categories.';

  @override
  String get something_went_wrong => 'Alguna cosa ha anat malament';

  @override
  String get technical_details => 'Detalls tècnics';

  @override
  String get link => 'Enllaç';

  @override
  String get url => 'URL';

  @override
  String get open_in_new_tab => 'Obre en una pestanya nova';

  @override
  String get remove => 'Elimina';

  @override
  String get remove_download_confirm_body =>
      'Això elimina la còpia baixada d\'aquest dispositiu. El sender en si no s\'elimina: hauràs de tornar-lo a baixar per utilitzar-lo sense connexió.';

  @override
  String get apply => 'Aplica';

  @override
  String get add_at_least_2_anchors_hint =>
      'Afegeix com a mínim 2 àncores per veure el perfil d\'elevació.';

  @override
  String get reverse_direction => 'Inverteix la direcció';

  @override
  String get delete_all => 'Elimina-ho tot';

  @override
  String get auto_routing => 'Encaminament automàtic';

  @override
  String get auto_routing_hint =>
      'Segueix automàticament carreteres i camins entre les àncores.';

  @override
  String get travel_profile => 'Perfil de desplaçament';

  @override
  String get no_elevation_data => 'Sense dades d\'elevació';

  @override
  String get available_offline => 'Disponible sense connexió';

  @override
  String get no_lists_found => 'No s\'ha trobat cap llista';

  @override
  String get search_lists => 'Cerca llistes…';

  @override
  String get search_for_a_location => 'Cerca una ubicació';

  @override
  String no_results_for_query(String query) {
    return 'No hi ha resultats per a «$query»';
  }

  @override
  String get filter => 'Filtra';

  @override
  String get no_bio_yet => 'Encara no hi ha biografia.';

  @override
  String get show_more => 'Mostra\'n més';

  @override
  String get show_less => 'Mostra\'n menys';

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
  String get profile_feed_empty_own => 'Encara no tens cap activitat.';

  @override
  String profile_feed_empty_other(String username) {
    return '$username encara no té cap activitat.';
  }

  @override
  String get find_people => 'Cerca persones';

  @override
  String get profile_trails_empty_other_title =>
      'Encara no hi ha senders públics';

  @override
  String profile_trails_empty_other_body(String username) {
    return 'Els itineraris que $username faci públics apareixeran aquí.';
  }

  @override
  String get profile_lists_empty_own_title => 'Encara no hi ha llistes';

  @override
  String get profile_lists_empty_own_body =>
      'Lists group trails into collections, like a multi-day trek or your local favorites. Tap the plus button to create one.';

  @override
  String get profile_lists_empty_other_title =>
      'Encara no hi ha llistes públiques';

  @override
  String profile_lists_empty_other_body(String username) {
    return 'Les llistes que $username faci públiques apareixeran aquí.';
  }

  @override
  String get profile_following_empty_title => 'Encara no segueixes a ningú';

  @override
  String get profile_following_empty_own_body =>
      'Segueix persones per estar al dia de les seves rutes públiques més recents, incloent-hi persones d\'altres instàncies.';

  @override
  String profile_following_empty_other_body(String username) {
    return 'Els comptes que segueix $username apareixeran aquí.';
  }

  @override
  String get profile_followers_empty_title => 'Encara no hi ha seguidors';

  @override
  String get profile_followers_empty_own_body =>
      'Les persones que et segueixen apareixeran aquí i estaran al dia de les teves rutes públiques més recents.';

  @override
  String profile_followers_empty_other_body(String username) {
    return 'Les persones que segueixen $username apareixeran aquí.';
  }

  @override
  String get library_empty_title => 'No hi ha senders baixats';

  @override
  String get library_empty_body =>
      'Els senders que baixis es guarden aquí perquè els puguis obrir sense connexió.';

  @override
  String get library_empty_search_body =>
      'Prova un altre terme de cerca o esborra els filtres.';

  @override
  String get search_location => 'Cerca una ubicació';

  @override
  String no_servers_match_query(String query) {
    return 'No hi ha cap servidor que coincideixi amb «$query»';
  }

  @override
  String get use_custom_url_instead => 'Utilitza una URL personalitzada';

  @override
  String get reset_elevation_data => 'Reset elevation data';

  @override
  String get select_instance => 'Selecciona una instància';

  @override
  String get enter_server_url_hint =>
      'Introdueix l\'URL del servidor (p. ex. wanderer.to)';

  @override
  String get last_used => 'Últim ús';

  @override
  String get community_instances => 'Instàncies de la comunitat';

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
  String get search_library => 'Cerca a la biblioteca…';

  @override
  String language_and_units(String language, String units) {
    return '$language i $units';
  }

  @override
  String get edit_route => 'Edita la ruta';

  @override
  String get undo => 'Desfés';

  @override
  String get redo => 'Refés';

  @override
  String get bold => 'Negreta';

  @override
  String get italic => 'Cursiva';

  @override
  String get underline => 'Subratllat';

  @override
  String get bullet_list => 'Llista amb pics';

  @override
  String get mention_someone => 'Mention someone';

  @override
  String get ordered_list => 'Llista numerada';

  @override
  String get blockquote => 'Citació';

  @override
  String library_drafts(int n) {
    return 'Drafts ($n)';
  }

  @override
  String get library_empty_drafts_search_body => 'Try a different search term.';

  @override
  String get library_downloads => 'Downloaded';

  @override
  String get library => 'Biblioteca';

  @override
  String get settings_offline_regions_title => 'Mapes/regions sense connexió';

  @override
  String get regions_search_hint => 'Cerca regions';

  @override
  String get regions_dem_toggle_label => 'Baixa dades d\'elevació (DEM)';

  @override
  String get regions_dem_toggle_caption =>
      'Afegeix ombrejat del relleu; augmenta la mida de la baixada';

  @override
  String get regions_update_available => 'Actualització disponible';

  @override
  String get regions_update_action => 'Actualitza';

  @override
  String get regions_retry => 'Torna-ho a provar';

  @override
  String get regions_not_yet_available => 'Encara no disponible';

  @override
  String get regions_build_failed => 'La compilació ha fallat';

  @override
  String regions_delete_confirm_title(String name) {
    return 'Voleu eliminar $name?';
  }

  @override
  String get regions_delete_confirm_body =>
      'Això elimina el mapa baixat i les dades d\'elevació d\'aquesta regió. Hauràs de tornar-los a baixar per utilitzar-los sense connexió.';

  @override
  String get regions_delete_confirm_action => 'Elimina';

  @override
  String regions_disk_usage_summary(String size, num count) {
    return '$size en ús en $count regió/regions baixades';
  }

  @override
  String get regions_empty_search_title => 'No hi ha regions coincidents';

  @override
  String get regions_empty_search_body => 'Prova un altre terme de cerca.';

  @override
  String get regions_empty_catalog_title =>
      'No hi ha regions sense connexió disponibles';

  @override
  String get regions_empty_catalog_body =>
      'Demana a l\'administrador de la teva instància de Wanderer que configuri regions per baixar.';

  @override
  String get regions_vector_tile_title => 'Vector';

  @override
  String get regions_dem_tile_title => 'Dades d\'elevació';

  @override
  String get regions_download_failed => 'La baixada ha fallat';

  @override
  String get regions_dem_locked_subtitle => 'Baixa primer les dades del mapa';

  @override
  String get regions_offline_unavailable_title =>
      'No es poden carregar les regions';

  @override
  String get regions_offline_unavailable_body =>
      'Connecta\'t a internet per explorar i gestionar les regions que es poden baixar.';

  @override
  String get regions_map_geometry_failed =>
      'No s\'ha pogut carregar el contorn de la regió';

  @override
  String get regions_map_back_label => 'Torna a les regions';

  @override
  String regions_group_expand_label(String name) {
    return 'Desplega $name';
  }

  @override
  String regions_group_collapse_label(String name) {
    return 'Replega $name';
  }

  @override
  String get offline_title => 'Estàs sense connexió';

  @override
  String get offline_try_again => 'Torna-ho a provar';

  @override
  String get offline_map_body =>
      'Connecta\'t a internet per carregar el mapa. Els senders baixats encara estan disponibles.';

  @override
  String get offline_list_body =>
      'Connecta\'t a internet per carregar les llistes.';

  @override
  String get offline_profile_body =>
      'Connecta\'t a internet per carregar el teu perfil complet.';

  @override
  String get offline_settings_banner =>
      'Esteu sense connexió. La configuració és només de lectura fins que us torneu a connectar.';

  @override
  String get offline_action_unavailable =>
      'Estàs sense connexió: torna-ho a provar quan tornis a estar en línia.';

  @override
  String get offline_categories_body =>
      'Connecta\'t a internet per gestionar les categories.';

  @override
  String get offline_trail_search_body =>
      'Connecta\'t a internet per cercar senders. Els senders baixats encara estan disponibles.';

  @override
  String get selected_location => 'Ubicació seleccionada';

  @override
  String distance_from_your_location(String distance) {
    return '$distance fins a la vostra ubicació';
  }

  @override
  String get plan_route_from_here => 'Planifica la ruta des d\'aquí';

  @override
  String get recent_searches => 'Cerques recents';

  @override
  String get clear_search_history => 'Esborra l\'historial de cerca';

  @override
  String get clear_search_history_confirm =>
      'Voleu suprimir totes les cerques recents?';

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
  String get off_route_title => 'Has sortit del sender';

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
    return 'D\'aquí a $count metres: $instruction';
  }

  @override
  String spoken_turn_feet(int count, String instruction) {
    return 'D\'aquí a $count peus: $instruction';
  }

  @override
  String spoken_then_meters(int count, String instruction) {
    return 'Després, al cap de $count metres: $instruction';
  }

  @override
  String spoken_then_feet(int count, String instruction) {
    return 'Després, al cap de $count peus: $instruction';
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
  String get spoken_start => 'Som-hi';

  @override
  String get spoken_arrival => 'Sender completat';
}
