// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Czech (`cs`).
class AppLocalizationsCs extends AppLocalizations {
  AppLocalizationsCs([String locale = 'cs']) : super(locale);

  @override
  String get about => 'Informace';

  @override
  String get about_changelog => 'Co je nového';

  @override
  String get about_discord_subtitle => 'Popovídejte si s komunitou';

  @override
  String get about_github_subtitle =>
      'Zdrojový kód, hlášení problémů a příspěvky';

  @override
  String get about_license => 'Licence';

  @override
  String get about_licenses => 'Licence knihoven s otevřeným zdrojovým kódem';

  @override
  String get about_privacy_policy => 'Zásady ochrany osobních údajů';

  @override
  String get about_report_bug => 'Nahlásit chybu';

  @override
  String about_version(String version) {
    return 'Verze $version';
  }

  @override
  String get appearance => 'Vzhled';

  @override
  String get account => 'Účet';

  @override
  String get account_delete_confirm =>
      'Chystáte se smazat svůj účet. Smazány budou i všechny vaše trasy. Chcete pokračovat?';

  @override
  String get account_privacy => 'Soukromí účtu';

  @override
  String get add_bio => 'Přidat informace o mně';

  @override
  String get bio_saved_successfully => 'Bio saved successfully';

  @override
  String get add_waypoint => 'Přidat bod trasy';

  @override
  String get after => 'Po';

  @override
  String get all => 'Vše';

  @override
  String get altitude => 'Nadmořská výška';

  @override
  String get author => 'Autor';

  @override
  String get average_speed => 'Průměrná rychlost';

  @override
  String get background_location_body =>
      'Aplikace Wanderer shromažďuje údaje o poloze na pozadí, takže se vaše trasa nadále zaznamenává i při vypnuté obrazovce nebo zavřené aplikaci. Zaznamenaná trasa zůstává ve vašem zařízení, dokud se nerozhodnete ji uložit.\n\nSystém Android nabízí tuto možnost pouze v nastavení systému: otevřete Oprávnění → Poloha a vyberte možnost „Povolit vždy“.';

  @override
  String get background_location_confirm => 'Otevřít nastavení';

  @override
  String get background_location_title =>
      'Pokračovat v zaznamenávání na pozadí';

  @override
  String get basic_info => 'Základní informace';

  @override
  String get before => 'Před';

  @override
  String get by => 'od';

  @override
  String get cancel => 'Zrušit';

  @override
  String get discard => 'Zahodit';

  @override
  String get discard_trail_confirm => 'Zahodit tuto trasu a její změny?';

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
      other: 'Karet',
      few: 'Karty',
      one: 'Karta',
    );
    return '$_temp0';
  }

  @override
  String get categories => 'Kategorie';

  @override
  String get category => 'Kategorie';

  @override
  String get change_email => 'Změnit e-mail';

  @override
  String get change_password => 'Změnit heslo';

  @override
  String get clear_all => 'Vymazat vše';

  @override
  String get close => 'Zavřít';

  @override
  String comment(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Komentářů',
      few: 'Komentáře',
      one: 'Komentář',
    );
    return '$_temp0';
  }

  @override
  String get completed => 'Dokončeno';

  @override
  String get completion_status => 'Stav dokončení';

  @override
  String get confirm_deletion => 'Potvrdit odstranění';

  @override
  String get couldnt_start_navigation =>
      'Navigaci se nepodařilo spustit. Zkontrolujte připojení a zkuste to znovu.';

  @override
  String get location_services_disabled =>
      'Polohové služby jsou vypnuté. Zapněte GPS.';

  @override
  String get location_permission_denied => 'Povolte aplikaci přístup k poloze.';

  @override
  String get location_permission_permanently_denied =>
      'Přístup k poloze je trvale zamítnut. Povolte jej v nastavení.';

  @override
  String get location_unavailable =>
      'Vaši polohu se nepodařilo určit. Zkuste to znovu.';

  @override
  String get copy_link => 'Kopírovat odkaz';

  @override
  String get create_waypoint => 'Vytvořit bod trasy';

  @override
  String get creation_date => 'Datum vytvoření';

  @override
  String get current_password => 'Současné heslo';

  @override
  String get danger_zone => 'Nebezpečná zóna';

  @override
  String get date => 'Datum';

  @override
  String get delete => 'Vymazat';

  @override
  String get not_now => 'Teď ne';

  @override
  String get open => 'Otevřít';

  @override
  String get delete_account => 'Odstranit účet';

  @override
  String get delete_trail_confirm =>
      'Opravdu chcete tuto trasu smazat? Tuto akci nelze vrátit zpět.';

  @override
  String get delete_blocked_while_uploading =>
      'Tato trasa se právě nahrává. Počkejte na dokončení nahrávání a poté to zkuste znovu.';

  @override
  String get delete_unsynced_trail_confirm =>
      'Smazat tuto trasu? Ještě nebyla nahrána, takže tuto akci nelze vrátit zpět.';

  @override
  String get delete_needs_connection =>
      'Tato trasa již je na serveru. Chcete-li ji smazat, připojte se k internetu.';

  @override
  String get description => 'Popis';

  @override
  String get difficult => 'Náročné';

  @override
  String get difficulty => 'Obtížnost';

  @override
  String get directions => 'Navigovat na začátek trasy';

  @override
  String get distance => 'Vzdálenost';

  @override
  String get download => 'Stáhnout';

  @override
  String get duration => 'Doba trvání';

  @override
  String get easy => 'Snadné';

  @override
  String get edit => 'Upravit';

  @override
  String get edit_needs_connection =>
      'Úpravy se provádějí na kopii této trasy uložené na serveru. Chcete-li ji upravit, připojte se k internetu.';

  @override
  String get edit_waypoint => 'Upravit bod trasy';

  @override
  String get edited => 'upraveno';

  @override
  String get elevation_gain => 'Stoupání';

  @override
  String get elevation_loss => 'Klesání';

  @override
  String get elevation_no_terrain_data =>
      'Pro tuto trasu nejsou k dispozici použitelná výšková data terénu. Nic se nezměnilo.';

  @override
  String get elevation_profile => 'Výškový profil';

  @override
  String get elevation_update_failed =>
      'Výškové údaje se nepodařilo aktualizovat. Nic se nezměnilo.';

  @override
  String get elevation_updated => 'Výškové údaje byly aktualizovány';

  @override
  String get email => 'E-mail';

  @override
  String get email_not_unique => 'Tato e-mailová adresa je již obsazena.';

  @override
  String get email_updated => 'E-mail byl aktualizován';

  @override
  String get error_deleting_trail => 'Chyba při mazání trasy';

  @override
  String get error_reading_file => 'Soubor nelze načíst';

  @override
  String get error_saving_settings => 'Chyba při ukládání nastavení';

  @override
  String get error_saving_trail => 'Chyba při ukládání trasy';

  @override
  String get error_updating_password => 'Chyba během aktualizace hesla';

  @override
  String get explore => 'Objevování';

  @override
  String get exit_navigation => 'Ukončit';

  @override
  String get stop_navigation_confirm =>
      'Zastavit navigaci a vrátit se k trase?';

  @override
  String get stop_recording => 'Zastavit záznam';

  @override
  String get stop_recording_confirm => 'Zastavit záznam trasy?';

  @override
  String get search_this_area => 'Hledat v této oblasti';

  @override
  String get filter_category_deselect_hint =>
      'Dlouhým stisknutím kategorie zrušíte její výběr';

  @override
  String get filter_tags => 'Filtrovat podle štítků';

  @override
  String get filter_trails => 'Filtrovat trasy';

  @override
  String get finish => 'Konec';

  @override
  String get finish_disabled_hint =>
      'K dokončení trasy přidejte alespoň 2 body trasy.';

  @override
  String get follow => 'Sledovat';

  @override
  String get followers => 'Sledující';

  @override
  String get following => 'Sleduji';

  @override
  String get from_photos => 'Z fotografií';

  @override
  String get gpx_error_malformed => 'Soubor GPX se nepodařilo přečíst.';

  @override
  String get gpx_error_too_complex =>
      'Trasa v souboru GPX je příliš složitá a nelze ji zpracovat.';

  @override
  String get gpx_error_too_large => 'Soubor GPX je příliš velký.';

  @override
  String get gpx_error_truncated =>
      'Soubor GPX je neúplný. Exportujte ho znovu a opakujte pokus.';

  @override
  String get help => 'Nápověda';

  @override
  String get hiking => 'Turistika';

  @override
  String get home => 'Hlavní stránka';

  @override
  String get icon => 'Ikona';

  @override
  String get imperial => 'Imperiální jednotky';

  @override
  String get joined => 'Členem od';

  @override
  String get language => 'Jazyk';

  @override
  String get latitude => 'Zeměpisná šířka';

  @override
  String get like_status => 'Status „Líbí se mi“';

  @override
  String get liked => 'Líbí se mi';

  @override
  String get likes => 'Líbí se';

  @override
  String list(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Seznamů',
      few: 'Seznamy',
      one: 'Seznam',
    );
    return '$_temp0';
  }

  @override
  String get location => 'Poloha';

  @override
  String get locations => 'Místa';

  @override
  String get center_on_my_location => 'Vycentrovat na mou polohu';

  @override
  String get location_tracking_notification_title => 'wanderer';

  @override
  String get location_tracking_notification_text => 'Probíhá záznam trasy';

  @override
  String location_tracking_notification_text_navigating(String trail) {
    return 'Navigace po trase $trail';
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
  String get login => 'Přihlásit se';

  @override
  String get logout => 'Odhlásit se';

  @override
  String get longitude => 'Zeměpisná délka';

  @override
  String get map => 'Mapa';

  @override
  String get metric => 'Metrické jednotky';

  @override
  String get moderate => 'Středně náročné';

  @override
  String get my_account => 'Můj účet';

  @override
  String in_distance(String distance) {
    return 'za $distance';
  }

  @override
  String get name => 'Název';

  @override
  String get navigate => 'Navigovat';

  @override
  String get new_password => 'Nové heslo';

  @override
  String get new_password_success => 'Nové heslo bylo nastaveno';

  @override
  String get new_trail => 'Nová trasa';

  @override
  String get trail_source_planner => 'Otevřít plánovač tras';

  @override
  String get trail_source_planner_description =>
      'Nakreslete na mapu novou trasu bod po bodu.';

  @override
  String get trail_source_record => 'Zaznamenat trasu';

  @override
  String get trail_source_record_description =>
      'Sledujte své aktuální souřadnice a zaznamenávejte cestu v reálném čase.';

  @override
  String get trail_source_import => 'Importovat soubor';

  @override
  String get trail_source_import_description =>
      'Nahrajte soubory GPX, KML, KMZ, TCX nebo FIT přímo z úložiště zařízení.';

  @override
  String get trail_source_import_error => 'Soubor se nepodařilo importovat';

  @override
  String get trail_source_offline_import_error =>
      'Offline lze importovat pouze soubory GPX';

  @override
  String get no_comments_so_far => 'Zatím žádné komentáře';

  @override
  String get no_data => 'Žádná data';

  @override
  String get no_description_for_now => 'Zatím bez popisu';

  @override
  String get no_difficulty => 'Neuvedeno';

  @override
  String get no_gps_data_in_image => 'Obrázek neobsahuje GPS data';

  @override
  String get no_preference => 'Bez preference';

  @override
  String get no_trails_found => 'Nebyly nalezeny žádné trasy';

  @override
  String get not_completed => 'Nedokončeno';

  @override
  String get notifications => 'Oznámení';

  @override
  String get only_me => 'Jen já';

  @override
  String get or => 'nebo';

  @override
  String get own_trails_empty_body =>
      'Trasy, které zaznamenáte nebo uložíte offline, se zobrazí zde a automaticky se nahrají, jakmile budete znovu online.';

  @override
  String get own_trails_empty_title => 'Zatím nic uloženo';

  @override
  String get own_trails_offline_banner =>
      'Offline — zobrazují se pouze trasy v tomto zařízení.';

  @override
  String get trails_on_device => 'Trasy (v zařízení)';

  @override
  String get pause => 'Pozastavit';

  @override
  String get password => 'Heslo';

  @override
  String get password_confirm => 'Potvrďte heslo';

  @override
  String get passwords_must_match => 'Hesla se musí shodovat';

  @override
  String photo_copy_failed_toast(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Trasa byla uložena, ale $count fotografií se nepodařilo uložit.',
      few: 'Trasa byla uložena, ale $count fotografie se nepodařilo uložit.',
      one: 'Trasa byla uložena, ale 1 fotografii se nepodařilo uložit.',
    );
    return '$_temp0';
  }

  @override
  String get photos => 'Fotografie a videa';

  @override
  String photos_skipped_no_gps(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count fotografií přeskočeno — chybí data GPS',
      few: '$count fotografie přeskočeny — chybí data GPS',
      one: '1 fotografie přeskočena — chybí data GPS',
    );
    return '$_temp0';
  }

  @override
  String get privacy => 'Soukromí';

  @override
  String get private => 'Soukromé';

  @override
  String get profile => 'Profil';

  @override
  String get public => 'Veřejné';

  @override
  String get reached_end_of_trail => 'Dorazili jste na konec trasy.';

  @override
  String get register => 'Registrace';

  @override
  String get reorder_photos_hint =>
      'Dlouhým stisknutím a přetažením změníte pořadí fotografií.';

  @override
  String get reset => 'Zrušit filtry';

  @override
  String get resume => 'Pokračovat';

  @override
  String resume_navigation_prompt(String trail) {
    return 'Pokračovat v navigaci po trase $trail?';
  }

  @override
  String get resume_recording_prompt => 'Pokračovat v záznamu trasy?';

  @override
  String route(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Tras',
      few: 'Trasy',
      one: 'Trasa',
    );
    return '$_temp0';
  }

  @override
  String get follow_roads => 'Vést po cestách';

  @override
  String get follow_roads_description =>
      'Přizpůsobit zaznamenanou trasu nejbližším silnicím a stezkám.';

  @override
  String get follow_roads_saved_description =>
      'Přizpůsobit uloženou trasu nejbližším silnicím a stezkám. Původní výškové údaje se nahradí hodnotami z mapy.';

  @override
  String get recalculate_heights => 'Přepočítat nadmořské výšky';

  @override
  String get recalculate_heights_description =>
      'Nahradit zaznamenané údaje o nadmořské výšce z GPS přesnějšími hodnotami z mapy.';

  @override
  String get recalculate_heights_on_upload =>
      'Při nahrání trasy server nahradí původní výškové údaje hodnotami z mapy.';

  @override
  String get recalculate_heights_follow_roads =>
      'S volbou „Vést po cestách“ je přepočet vždy zapnutý. Body přesunuté na cesty nemají vlastní údaj o nadmořské výšce.';

  @override
  String get trail_saved_elevation_failed =>
      'Trasa byla uložena, ale výškové údaje se nepodařilo aktualizovat.';

  @override
  String get track_transform_failed =>
      'Trasu se nepodařilo upravit. Zkontrolujte připojení a zkuste to znovu.';

  @override
  String get save => 'Uložit';

  @override
  String get save_track => 'Uložit trasu';

  @override
  String get search => 'Vyhledat';

  @override
  String get search_for_trails_places => 'Vyhledat trasy, seznamy, místa';

  @override
  String get select_date => 'Vybrat datum';

  @override
  String get settings => 'Nastavení';

  @override
  String get settings_notification_comment_mention =>
      'Někdo vás zmínil v komentáři';

  @override
  String get settings_notification_list_share => 'Někdo s vámi sdílel seznam';

  @override
  String get settings_notification_new_follower => 'Máte nového sledujícího';

  @override
  String get settings_notification_summit_log_create =>
      'Někdo přidal záznam o výstupu na vaší trase';

  @override
  String get settings_notification_summit_log_mention =>
      'Někdo vás zmínil v záznamu o výstupu';

  @override
  String get settings_notification_trail_comment =>
      'Někdo zanechal komentář k vaší trase';

  @override
  String get settings_notification_trail_like => 'Někomu se líbí vaše trasa';

  @override
  String get settings_notification_trail_mention => 'Někdo vás zmínil u trasy';

  @override
  String get settings_notification_trail_share => 'Někdo s vámi sdílel trasu';

  @override
  String get settings_privacy_account_private =>
      'Váš profil vidíte pouze vy. Nebudete se zobrazovat ve výsledcích vyhledávání. Ostatní uživatelé vás nemohou sledovat ani s vámi sdílet trasy. Stále však můžete trasy nebo seznamy zveřejňovat.';

  @override
  String get settings_privacy_account_public =>
      'Váš profil může vidět kdokoli. Budete se zobrazovat ve výsledcích vyhledávání. Ostatní uživatelé vás mohou sledovat a sdílet s vámi trasy.';

  @override
  String get settings_privacy_lists_private =>
      'Vaše seznamy jsou ve výchozím nastavení soukromé. Nikdo kromě vás je neuvidí. Toto nastavení můžete u jednotlivých seznamů kdykoli změnit.';

  @override
  String get settings_privacy_lists_public =>
      'Vaše seznamy jsou ve výchozím nastavení veřejné. Uvidí je kdokoli. Toto nastavení můžete u jednotlivých seznamů kdykoli změnit.';

  @override
  String get settings_privacy_trails_private =>
      'Vaše trasy jsou ve výchozím nastavení soukromé. Nikdo kromě vás je neuvidí. Toto nastavení můžete u jednotlivých tras kdykoli změnit.';

  @override
  String get settings_privacy_trails_public =>
      'Vaše trasy jsou ve výchozím nastavení veřejné. Uvidí je kdokoli. Toto nastavení můžete u jednotlivých tras kdykoli změnit.';

  @override
  String get share => 'Sdílet';

  @override
  String get share_profile => 'Sdílet profil';

  @override
  String get shared => 'Sdíleno se mnou';

  @override
  String get shortcut_new_trail => 'Nová trasa';

  @override
  String get show_on_map => 'Zobrazit na mapě';

  @override
  String signout_unsynced_warning(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Máte $count dosud nenahraných tras. Odhlášením je nesmažete — po opětovném přihlášení zde zůstanou — ale do té doby se nenahrají.',
      few:
          'Máte $count dosud nenahrané trasy. Odhlášením je nesmažete — po opětovném přihlášení zde zůstanou — ale do té doby se nenahrají.',
      one: 'Máte 1 dosud nenahranou trasu. Odhlášením ji nesmažete — po opětovném přihlášení zde zůstane — ale do té doby se nenahraje.',
    );
    return '$_temp0';
  }

  @override
  String get slogan => 'Vaše trasy. Vaše data. Váš server.';

  @override
  String get sort => 'Seřadit';

  @override
  String get speed => 'Rychlost';

  @override
  String get start => 'Start';

  @override
  String get subcategories => 'Podkategorie';

  @override
  String get summit_book => 'Vrcholová kniha';

  @override
  String get sync_discard_draft_confirm =>
      'Smazat tento záznam? Zatím nebyl nikam nahrán.';

  @override
  String get sync_draft => 'Koncept';

  @override
  String get sync_failed => 'Nahrávání selhalo · Klepnutím opakujete';

  @override
  String get sync_pending => 'Čeká na nahrání';

  @override
  String get sync_section_failed_body =>
      'Trasu se nepodařilo nahrát. Zkuste to znovu.';

  @override
  String get sync_section_pending_online_body =>
      'Trasa se za chvíli automaticky nahraje.';

  @override
  String get sync_section_uploading_body => 'Trasa se odesílá na váš server.';

  @override
  String get sync_section_draft_body =>
      'Tento záznam je uložen pouze v tomto zařízení.';

  @override
  String get sync_section_draft_title => 'Zatím nenahráno';

  @override
  String get sync_section_failed_title => 'Nahrávání selhalo';

  @override
  String get sync_section_pending_offline_body =>
      'Trasa se nahraje, jakmile budete znovu online.';

  @override
  String get sync_section_retry => 'Opakovat';

  @override
  String get sync_section_upload => 'Nahrát';

  @override
  String get sync_section_upload_now => 'Nahrát nyní';

  @override
  String get sync_uploading => 'Nahrávání…';

  @override
  String get tags => 'Štítky';

  @override
  String get theme_dark => 'Tmavý';

  @override
  String get theme_light => 'Světlý';

  @override
  String get theme_system => 'Podle systému';

  @override
  String get time_in_motion => 'Čas v pohybu';

  @override
  String trail(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Tras',
      few: 'Trasy',
      one: 'Trasa',
    );
    return '$_temp0';
  }

  @override
  String get trail_saved_successfully => 'Trasa úspěšně uložena';

  @override
  String get trail_not_on_this_device =>
      'Tato trasa již není v tomto zařízení.';

  @override
  String get trail_uploaded_reopen_to_edit =>
      'Nahrávání této trasy bylo dokončeno. Chcete-li pokračovat v úpravách, znovu ji otevřete ze svých tras.';

  @override
  String get some_waypoints_failed_to_save =>
      'Trasa byla uložena, některé body trasy se však nepodařilo uložit';

  @override
  String get units => 'Jednotky';

  @override
  String get update_elevation_with_terrain_data =>
      'Přepočítat výškové údaje podle terénu';

  @override
  String get users => 'Uživatelé';

  @override
  String get username => 'Uživatelské jméno';

  @override
  String get username_not_unique =>
      'Toto uživatelské jméno je již obsazeno. Zkuste prosím jiné.';

  @override
  String get visibilty_status => 'Stav viditelnosti';

  @override
  String get web => 'App and web';

  @override
  String waypoints(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Bodů trasy',
      few: 'Body trasy',
      one: 'Bod trasy',
    );
    return '$_temp0';
  }

  @override
  String get welcome_to => 'Vítejte v aplikaci';

  @override
  String get wrong_username_or_password =>
      'Nesprávné uživatelské jméno nebo heslo';

  @override
  String get oauth_provider_unavailable =>
      'Server už tento způsob přihlášení nenabízí.';

  @override
  String get oauth_login_rate_limited =>
      'Příliš mnoho pokusů o přihlášení z vaší sítě. Zkuste to znovu za minutu.';

  @override
  String oauth_login_rate_limited_seconds(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: '$seconds sekund',
      few: '$seconds sekundy',
      one: '1 sekundu',
    );
    return 'Příliš mnoho pokusů o přihlášení z vaší sítě. Zkuste to znovu za $_temp0.';
  }

  @override
  String get oauth_login_server_unavailable =>
      'Server je dočasně nedostupný. Zkuste se přihlásit později.';

  @override
  String get oauth_login_rejected =>
      'Server nemohl zahájit přihlášení. Zkuste to znovu. Pokud potíže přetrvávají, aktualizujte aplikaci.';

  @override
  String get server_incompatible_title => 'Nepodporovaný server';

  @override
  String get server_incompatible =>
      'Na tomto serveru běží verze Wandereru, kterou aplikace nepodporuje. Přihlásit se budete moci po aktualizaci serveru.';

  @override
  String server_incompatible_version(String version) {
    return 'Verze serveru: $version';
  }

  @override
  String get server_incompatible_docs => 'Jak aktualizovat server';

  @override
  String get you_have_arrived => 'Dorazili jste';

  @override
  String get settings_categories_confirm_disable_title =>
      'Skrýt tuto kategorii?';

  @override
  String get settings_categories_confirm_disable_subcategory_title =>
      'Skrýt tuto podkategorii?';

  @override
  String settings_categories_confirm_disable_body(int count) {
    return 'Počet dotčených tras: $count. Trasy zůstanou zveřejněné, ale tento filtr bude skrytý.';
  }

  @override
  String get settings_categories_confirm_view_trails => 'Zobrazit trasy';

  @override
  String get settings_categories_confirm_disable_confirm => 'Přesto skrýt';

  @override
  String get settings_categories_empty_title => 'Žádné podkategorie';

  @override
  String get settings_categories_empty_body =>
      'Tato kategorie nemá žádné podkategorie, které by bylo možné nastavit.';

  @override
  String get settings_categories_reorder_hint =>
      'Kategorie určují, které typy tras uvidíte a v jakém pořadí. Vypnutím kategorie ji skryjete ve filtrech — vaše trasy zůstanou zveřejněné, pouze se přestanou zobrazovat pod touto kategorií. Klepnutím na kategorii můžete samostatně spravovat její podkategorie.\n\nChcete-li změnit pořadí, dlouze stiskněte řádek a přetáhněte jej na nové místo. Zvolené pořadí se použije všude, kde se zobrazují kategorie.';

  @override
  String get something_went_wrong => 'Něco se pokazilo';

  @override
  String get technical_details => 'Technické podrobnosti';

  @override
  String get link => 'Odkaz';

  @override
  String get url => 'Adresa URL';

  @override
  String get open_in_new_tab => 'Otevřít na nové kartě';

  @override
  String get remove => 'Odebrat';

  @override
  String get remove_download_confirm_body =>
      'Tímto odeberete staženou kopii z tohoto zařízení. Samotná trasa nebude smazána — pro použití offline ji budete muset stáhnout znovu.';

  @override
  String get apply => 'Použít';

  @override
  String get add_at_least_2_anchors_hint =>
      'K zobrazení výškového profilu přidejte alespoň 2 body trasy.';

  @override
  String get reverse_direction => 'Obrátit směr';

  @override
  String get delete_all => 'Vymazat vše';

  @override
  String get auto_routing => 'Automatické trasování';

  @override
  String get auto_routing_hint =>
      'Automaticky vést po silnicích a cestách mezi body trasy.';

  @override
  String get travel_profile => 'Způsob přesunu';

  @override
  String get no_elevation_data => 'Chybí údaje o nadmořské výšce';

  @override
  String get available_offline => 'Dostupné offline';

  @override
  String get no_lists_found => 'Nebyly nalezeny žádné seznamy';

  @override
  String get search_lists => 'Vyhledat v seznamech…';

  @override
  String get search_for_a_location => 'Vyhledat místo';

  @override
  String no_results_for_query(String query) {
    return 'Pro „$query“ nebyly nalezeny žádné výsledky';
  }

  @override
  String get filter => 'Filtrovat';

  @override
  String get no_bio_yet => 'Zatím bez informací o uživateli.';

  @override
  String get show_more => 'Zobrazit více';

  @override
  String get show_less => 'Zobrazit méně';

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
  String get profile_feed_empty_own => 'Zatím nemáte žádnou aktivitu.';

  @override
  String profile_feed_empty_other(String username) {
    return '$username zatím nemá žádnou aktivitu.';
  }

  @override
  String get find_people => 'Vyhledat lidi';

  @override
  String get profile_trails_empty_other_title => 'Zatím žádné veřejné trasy';

  @override
  String profile_trails_empty_other_body(String username) {
    return 'Zde se zobrazí trasy, které $username zveřejní.';
  }

  @override
  String get profile_lists_empty_own_title => 'Zatím žádné seznamy';

  @override
  String get profile_lists_empty_own_body =>
      'Lists group trails into collections, like a multi-day trek or your local favorites. Tap the plus button to create one.';

  @override
  String get profile_lists_empty_other_title => 'Zatím žádné veřejné seznamy';

  @override
  String profile_lists_empty_other_body(String username) {
    return 'Zde se zobrazí seznamy, které $username zveřejní.';
  }

  @override
  String get profile_following_empty_title => 'Zatím žádné sledované účty';

  @override
  String get profile_following_empty_own_body =>
      'Sledujte ostatní a mějte přehled o jejich nejnovějších veřejných trasách. Sledovat můžete i lidi z jiných instancí.';

  @override
  String profile_following_empty_other_body(String username) {
    return 'Zde se zobrazí účty, které $username sleduje.';
  }

  @override
  String get profile_followers_empty_title => 'Zatím žádní sledující';

  @override
  String get profile_followers_empty_own_body =>
      'Zde se zobrazí lidé, kteří vás sledují. Budou mít přehled o vašich nejnovějších veřejných trasách.';

  @override
  String profile_followers_empty_other_body(String username) {
    return 'Zde se zobrazí lidé, kteří sledují účet $username.';
  }

  @override
  String get library_empty_title => 'Žádné stažené trasy';

  @override
  String get library_empty_body =>
      'Stažené trasy jsou uloženy zde, abyste je mohli otevírat offline.';

  @override
  String get library_empty_search_body =>
      'Zkuste jiný hledaný výraz nebo vymažte filtry.';

  @override
  String get search_location => 'Vyhledat místo';

  @override
  String no_servers_match_query(String query) {
    return 'Výrazu „$query“ neodpovídají žádné servery';
  }

  @override
  String get use_custom_url_instead => 'Místo toho použít vlastní URL';

  @override
  String get reset_elevation_data => 'Obnovit původní výškové údaje';

  @override
  String get select_instance => 'Vybrat instanci';

  @override
  String get enter_server_url_hint => 'Zadejte URL serveru (např. wanderer.to)';

  @override
  String get last_used => 'Naposledy použité';

  @override
  String get community_instances => 'Komunitní instance';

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
  String get search_library => 'Prohledat knihovnu…';

  @override
  String language_and_units(String language, String units) {
    return '$language a $units';
  }

  @override
  String get edit_route => 'Upravit trasu';

  @override
  String get undo => 'Vrátit zpět';

  @override
  String get redo => 'Znovu';

  @override
  String get bold => 'Tučně';

  @override
  String get italic => 'Kurzíva';

  @override
  String get underline => 'Podtržení';

  @override
  String get bullet_list => 'Seznam s odrážkami';

  @override
  String get mention_someone => 'Mention someone';

  @override
  String get ordered_list => 'Číslovaný seznam';

  @override
  String get blockquote => 'Citace';

  @override
  String library_drafts(int n) {
    return 'Drafts ($n)';
  }

  @override
  String get library_empty_drafts_search_body => 'Try a different search term.';

  @override
  String get library_downloads => 'Downloaded';

  @override
  String get library => 'Knihovna';

  @override
  String get settings_offline_regions_title => 'Offline mapy a oblasti';

  @override
  String get regions_search_hint => 'Vyhledat oblasti';

  @override
  String get regions_dem_toggle_label => 'Stáhnout výšková data (DEM)';

  @override
  String get regions_dem_toggle_caption =>
      'Přidá stínování reliéfu; zvětší velikost stahovaných dat';

  @override
  String get regions_update_available => 'Je dostupná aktualizace';

  @override
  String get regions_update_action => 'Aktualizovat';

  @override
  String get regions_retry => 'Opakovat';

  @override
  String get regions_not_yet_available => 'Zatím nedostupné';

  @override
  String get regions_build_failed => 'Příprava selhala';

  @override
  String regions_delete_confirm_title(String name) {
    return 'Smazat oblast $name?';
  }

  @override
  String get regions_delete_confirm_body =>
      'Tímto smažete staženou mapu a výšková data této oblasti. Pro použití offline je budete muset stáhnout znovu.';

  @override
  String get regions_delete_confirm_action => 'Vymazat';

  @override
  String regions_disk_usage_summary(String size, num count) {
    return 'Stažených oblastí: $count · využito $size';
  }

  @override
  String get regions_empty_search_title => 'Žádné odpovídající oblasti';

  @override
  String get regions_empty_search_body => 'Zkuste jiný hledaný výraz.';

  @override
  String get regions_empty_catalog_title =>
      'Nejsou dostupné žádné offline oblasti';

  @override
  String get regions_empty_catalog_body =>
      'Požádejte správce své instance Wandereru, aby nastavil oblasti ke stažení.';

  @override
  String get regions_vector_tile_title => 'Vektorová mapa';

  @override
  String get regions_dem_tile_title => 'Výšková data';

  @override
  String get regions_download_failed => 'Stahování selhalo';

  @override
  String get regions_dem_locked_subtitle => 'Nejprve stáhněte mapová data';

  @override
  String get regions_offline_unavailable_title => 'Oblasti nelze načíst';

  @override
  String get regions_offline_unavailable_body =>
      'Chcete-li procházet a spravovat oblasti ke stažení, připojte se k internetu.';

  @override
  String get regions_map_geometry_failed =>
      'Obrys oblasti se nepodařilo načíst';

  @override
  String get regions_map_back_label => 'Zpět na oblasti';

  @override
  String regions_group_expand_label(String name) {
    return 'Rozbalit $name';
  }

  @override
  String regions_group_collapse_label(String name) {
    return 'Sbalit $name';
  }

  @override
  String get offline_title => 'Jste offline';

  @override
  String get offline_try_again => 'Zkusit znovu';

  @override
  String get offline_map_body =>
      'Chcete-li načíst mapu, připojte se k internetu. Stažené trasy jsou nadále dostupné.';

  @override
  String get offline_list_body =>
      'Chcete-li načíst seznamy, připojte se k internetu.';

  @override
  String get offline_profile_body =>
      'Chcete-li načíst celý profil, připojte se k internetu.';

  @override
  String get offline_settings_banner =>
      'Jste offline. Nastavení je až do obnovení připojení pouze pro čtení.';

  @override
  String get offline_action_unavailable =>
      'Jste offline — zkuste to znovu, až budete opět online.';

  @override
  String get offline_categories_body =>
      'Chcete-li spravovat kategorie, připojte se k internetu.';

  @override
  String get offline_trail_search_body =>
      'Chcete-li vyhledávat trasy, připojte se k internetu. Stažené trasy jsou nadále dostupné.';

  @override
  String get selected_location => 'Vybrané místo';

  @override
  String distance_from_your_location(String distance) {
    return '$distance od vaší polohy';
  }

  @override
  String get plan_route_from_here => 'Naplánovat trasu odtud';

  @override
  String get recent_searches => 'Nedávná vyhledávání';

  @override
  String get clear_search_history => 'Vymazat historii vyhledávání';

  @override
  String get clear_search_history_confirm =>
      'Odstranit všechna nedávná vyhledávání?';

  @override
  String get destination => 'Cíl';

  @override
  String get show_track => 'Zobrazit plánovanou trasu';

  @override
  String get add_comment => 'Přidat komentář';

  @override
  String get edit_comment => 'Upravit komentář';

  @override
  String get post_comment => 'Zveřejnit';

  @override
  String get delete_comment_confirm =>
      'Smazat tento komentář? Tuto akci nelze vrátit zpět.';

  @override
  String get discard_comment_confirm => 'Zahodit rozepsaný komentář?';

  @override
  String get error_saving_comment =>
      'Komentář se nepodařilo uložit. Zkuste to znovu.';

  @override
  String get error_deleting_comment => 'Chyba při mazání komentáře';

  @override
  String get comment_placeholder => 'Napište komentář…';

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
