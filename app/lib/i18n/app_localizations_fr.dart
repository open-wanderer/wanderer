// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for French (`fr`).
class AppLocalizationsFr extends AppLocalizations {
  AppLocalizationsFr([String locale = 'fr']) : super(locale);

  @override
  String get about => 'Informations';

  @override
  String get about_changelog => 'Nouveautés';

  @override
  String get about_discord_subtitle => 'Discuter avec la communauté';

  @override
  String get about_github_subtitle => 'Code source, tickets et contributions';

  @override
  String get about_license => 'Licence';

  @override
  String get about_licenses => 'Licences open source';

  @override
  String get about_privacy_policy => 'Politique de confidentialité';

  @override
  String get about_report_bug => 'Signaler un bug';

  @override
  String about_version(String version) {
    return 'Version $version';
  }

  @override
  String get appearance => 'Apparence';

  @override
  String get account => 'Compte';

  @override
  String get account_delete_confirm =>
      'Vous êtes sur le point de supprimer votre compte. Tous vos itinéraires seront également supprimés. Voulez-vous continuer ?';

  @override
  String get account_privacy => 'Protection de la vie privée';

  @override
  String get add_bio => 'Ajouter une description';

  @override
  String get bio_saved_successfully => 'Bio saved successfully';

  @override
  String get add_waypoint => 'Ajouter un point de passage';

  @override
  String get after => 'Après';

  @override
  String get all => 'Tout';

  @override
  String get altitude => 'Altitude';

  @override
  String get author => 'Auteur';

  @override
  String get average_speed => 'Vitesse Moy.';

  @override
  String get background_location_body =>
      'wanderer collecte des données de localisation en arrière-plan afin de poursuivre l\'enregistrement de votre itinéraire lorsque l\'écran est éteint ou que l\'application est fermée. La trace enregistrée reste sur votre appareil jusqu\'à ce que vous choisissiez d\'enregistrer l\'itinéraire.\n\nAndroid ne propose cette option que dans les paramètres système : ouvrez Autorisations → Position et choisissez « Toujours autoriser ».';

  @override
  String get background_location_confirm => 'Ouvrir les paramètres';

  @override
  String get background_location_title =>
      'Poursuivre l\'enregistrement en arrière-plan';

  @override
  String get basic_info => 'Informations de base';

  @override
  String get before => 'Avant le';

  @override
  String get by => 'par';

  @override
  String get cancel => 'Annuler';

  @override
  String get discard => 'Abandonner';

  @override
  String get discard_trail_confirm =>
      'Abandonner cet itinéraire et ses modifications ?';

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
      other: 'Tuiles',
      one: 'Tuile',
    );
    return '$_temp0';
  }

  @override
  String get categories => 'Catégories';

  @override
  String get category => 'Catégorie';

  @override
  String get change_email => 'Changer d\'email';

  @override
  String get change_password => 'Changer de mot de passe';

  @override
  String get clear_all => 'Tout effacer';

  @override
  String get close => 'Fermer';

  @override
  String comment(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Commentaires',
      one: 'Commentaire',
    );
    return '$_temp0';
  }

  @override
  String get completed => 'Terminé';

  @override
  String get completion_status => 'Statut';

  @override
  String get confirm_deletion => 'Confirmer la suppression';

  @override
  String get couldnt_start_navigation =>
      'Impossible de lancer la navigation. Vérifiez votre connexion et réessayez.';

  @override
  String get location_services_disabled =>
      'Les services de localisation sont désactivés. Activez le GPS pour utiliser la navigation.';

  @override
  String get location_permission_denied =>
      'L\'autorisation de localisation est requise pour la navigation.';

  @override
  String get location_permission_permanently_denied =>
      'L\'autorisation de localisation est refusée définitivement. Activez-la dans les paramètres.';

  @override
  String get location_unavailable =>
      'Impossible de déterminer votre position. Veuillez réessayer.';

  @override
  String get copy_link => 'Copier le lien';

  @override
  String get create_waypoint => 'Créer un point de passage';

  @override
  String get creation_date => 'Date de création';

  @override
  String get current_password => 'Mot de passe actuel';

  @override
  String get danger_zone => 'Zone de danger';

  @override
  String get date => 'Date';

  @override
  String get delete => 'Supprimer';

  @override
  String get not_now => 'Pas maintenant';

  @override
  String get open => 'Ouvrir';

  @override
  String get delete_account => 'Supprimer le compte';

  @override
  String get delete_trail_confirm =>
      'Voulez-vous vraiment supprimer cet itinéraire ? Cette action ne peut être annulée.';

  @override
  String get delete_blocked_while_uploading =>
      'Cet itinéraire est en cours d\'envoi. Attendez la fin de l\'envoi, puis réessayez.';

  @override
  String get delete_unsynced_trail_confirm =>
      'Supprimer cet itinéraire ? Il n\'a pas encore été envoyé, cette action est donc irréversible.';

  @override
  String get delete_needs_connection =>
      'Cet itinéraire est déjà sur le serveur. Connectez-vous à Internet pour le supprimer.';

  @override
  String get description => 'Description';

  @override
  String get difficult => 'Difficile';

  @override
  String get difficulty => 'Difficulté';

  @override
  String get directions => 'S\'y rendre';

  @override
  String get distance => 'Distance';

  @override
  String get download => 'Télécharger';

  @override
  String get duration => 'Durée';

  @override
  String get easy => 'Facile';

  @override
  String get edit => 'Modifier';

  @override
  String get edit_needs_connection =>
      'La modification porte sur la copie de cet itinéraire présente sur le serveur. Connectez-vous à Internet pour le modifier.';

  @override
  String get edit_waypoint => 'Éditer le point de passage';

  @override
  String get edited => 'modifié';

  @override
  String get elevation_gain => 'Dénivelé positif';

  @override
  String get elevation_loss => 'Dénivelé négatif';

  @override
  String get elevation_no_terrain_data =>
      'Aucune donnée de terrain exploitable pour cette trace. Rien n\'a été modifié.';

  @override
  String get elevation_profile => 'Profil altimétrique';

  @override
  String get elevation_update_failed =>
      'L\'altitude n\'a pas pu être mise à jour. Rien n\'a été modifié.';

  @override
  String get elevation_updated => 'Altitude mise à jour';

  @override
  String get email => 'E-mail';

  @override
  String get email_not_unique => 'Cette adresse e-mail est déjà utilisée.';

  @override
  String get email_updated => 'Adresse mail mise à jour';

  @override
  String get error_deleting_trail =>
      'Erreur lors de la suppression de l\'itinéraire';

  @override
  String get error_reading_file => 'Erreur de lecture du fichier';

  @override
  String get error_saving_settings =>
      'Erreur lors de l\'enregistrement des paramètres';

  @override
  String get error_saving_trail =>
      'Erreur lors de l\'enregistrement de l\'itinéraire';

  @override
  String get error_updating_password =>
      'Erreur lors de la mise à jour du mot de passe';

  @override
  String get explore => 'Explorer';

  @override
  String get exit_navigation => 'Quitter';

  @override
  String get stop_navigation_confirm =>
      'Arrêter la navigation et revenir à l\'itinéraire ?';

  @override
  String get stop_recording => 'Arrêter l\'enregistrement';

  @override
  String get stop_recording_confirm => 'Arrêter l\'enregistrement ?';

  @override
  String get search_this_area => 'Rechercher dans cette zone';

  @override
  String get filter_category_deselect_hint =>
      'Appuyez et maintenez pour désélectionner une catégorie';

  @override
  String get filter_tags => 'Filtrer par étiquettes';

  @override
  String get filter_trails => 'Filtrer les itinéraires';

  @override
  String get finish => 'Arrivée';

  @override
  String get finish_disabled_hint =>
      'Ajoutez au moins 2 points d\'ancrage pour terminer votre itinéraire.';

  @override
  String get follow => 'Suivre';

  @override
  String get followers => 'Abonné(e)s';

  @override
  String get following => 'Abonnements';

  @override
  String get from_photos => 'Depuis les photos';

  @override
  String get gpx_error_malformed => 'Le fichier GPX n\'a pas pu être lu.';

  @override
  String get gpx_error_too_complex =>
      'La trace GPX est trop complexe pour être traitée.';

  @override
  String get gpx_error_too_large => 'Le fichier GPX est trop volumineux.';

  @override
  String get gpx_error_truncated =>
      'Le fichier GPX est incomplet. Exportez-le à nouveau, puis réessayez.';

  @override
  String get help => 'Aide';

  @override
  String get hiking => 'Randonnée';

  @override
  String get home => 'Accueil';

  @override
  String get icon => 'Icône';

  @override
  String get imperial => 'Impérial';

  @override
  String get joined => 'Rejoint';

  @override
  String get language => 'Langue';

  @override
  String get latitude => 'Latitude';

  @override
  String get like_status => 'Statut J\'aime';

  @override
  String get liked => 'Aimé';

  @override
  String get likes => '\"J\'aime\"';

  @override
  String list(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Listes',
      one: 'Liste',
    );
    return '$_temp0';
  }

  @override
  String get location => 'Localisation';

  @override
  String get locations => 'Lieux';

  @override
  String get center_on_my_location => 'Centrer sur ma position';

  @override
  String get location_tracking_notification_title => 'wanderer';

  @override
  String get location_tracking_notification_text =>
      'Enregistrement de votre itinéraire';

  @override
  String location_tracking_notification_text_navigating(String trail) {
    return 'Navigation sur $trail';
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
  String get login => 'Connexion';

  @override
  String get logout => 'Déconnexion';

  @override
  String get longitude => 'Longitude';

  @override
  String get map => 'Carte';

  @override
  String get metric => 'Métrique';

  @override
  String get moderate => 'Moyenne';

  @override
  String get my_account => 'Mon profil';

  @override
  String in_distance(String distance) {
    return 'dans $distance';
  }

  @override
  String get name => 'Nom de l\'itinéraire';

  @override
  String get navigate => 'Naviguer';

  @override
  String get new_password => 'Nouveau mot de passe';

  @override
  String get new_password_success => 'Le nouveau mot de passe a été enregistré';

  @override
  String get new_trail => 'Nouvel itinéraire';

  @override
  String get trail_source_planner => 'Ouvrir le planificateur d\'itinéraires';

  @override
  String get trail_source_planner_description =>
      'Tracez un nouvel itinéraire sur la carte, point par point.';

  @override
  String get trail_source_record => 'Enregistrer un itinéraire';

  @override
  String get trail_source_record_description =>
      'Suivez votre position en direct et enregistrez votre parcours en temps réel.';

  @override
  String get trail_source_import => 'Importer un fichier';

  @override
  String get trail_source_import_description =>
      'Importez des fichiers GPX, KML, KMZ, TCX ou FIT directement depuis le stockage de votre appareil.';

  @override
  String get trail_source_import_error => 'Impossible d\'importer le fichier';

  @override
  String get trail_source_offline_import_error =>
      'Seuls les fichiers GPX peuvent être importés hors ligne';

  @override
  String get no_comments_so_far => 'Aucun commentaire pour l\'instant';

  @override
  String get no_data => 'Pas de données';

  @override
  String get no_description_for_now => 'Pas de description pour le moment';

  @override
  String get no_difficulty => 'Non précisée';

  @override
  String get no_gps_data_in_image => 'Aucune donnée GPS dans l\'image';

  @override
  String get no_preference => 'Tout afficher';

  @override
  String get no_trails_found => 'Aucun itinéraire trouvé';

  @override
  String get not_completed => 'Non terminés';

  @override
  String get notifications => 'Notifications';

  @override
  String get only_me => 'Seulement moi';

  @override
  String get or => 'ou';

  @override
  String get own_trails_empty_body =>
      'Les itinéraires que vous enregistrez ou sauvegardez hors ligne apparaissent ici et sont envoyés automatiquement dès que vous êtes de nouveau en ligne.';

  @override
  String get own_trails_empty_title => 'Rien d\'enregistré pour l\'instant';

  @override
  String get own_trails_offline_banner =>
      'Hors ligne : seuls les itinéraires présents sur cet appareil sont affichés.';

  @override
  String get trails_on_device => 'Itinéraires (sur l\'appareil)';

  @override
  String get pause => 'Pause';

  @override
  String get password => 'Mot de passe';

  @override
  String get password_confirm => 'Confirmer le mot de passe';

  @override
  String get passwords_must_match =>
      'Les mots de passe doivent être identiques';

  @override
  String photo_copy_failed_toast(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Itinéraire enregistré, mais $count photos n\'ont pas pu l\'être.',
      one: 'Itinéraire enregistré, mais 1 photo n\'a pas pu l\'être.',
    );
    return '$_temp0';
  }

  @override
  String get photos => 'Photos et vidéos';

  @override
  String photos_skipped_no_gps(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos ignorées : aucune donnée GPS',
      one: '1 photo ignorée : aucune donnée GPS',
    );
    return '$_temp0';
  }

  @override
  String get privacy => 'Confidentialité';

  @override
  String get private => 'Privé';

  @override
  String get profile => 'Profil';

  @override
  String get public => 'Public';

  @override
  String get reached_end_of_trail =>
      'Vous avez atteint la fin de l\'itinéraire.';

  @override
  String get register => 'Créer un compte';

  @override
  String get reorder_photos_hint =>
      'Appuyez longuement et faites glisser pour réorganiser les photos.';

  @override
  String get reset => 'Réinitialiser';

  @override
  String get resume => 'Reprendre';

  @override
  String resume_navigation_prompt(String trail) {
    return 'Reprendre la navigation sur $trail ?';
  }

  @override
  String get resume_recording_prompt => 'Reprendre l\'enregistrement ?';

  @override
  String route(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Itinéraires',
      one: 'Itinéraire',
    );
    return '$_temp0';
  }

  @override
  String get follow_roads => 'Suivre les routes';

  @override
  String get follow_roads_description =>
      'Aligner la trace enregistrée sur les routes et sentiers les plus proches.';

  @override
  String get follow_roads_saved_description =>
      'Snap the saved track to the nearest roads and trails. Its elevation is replaced with values from the map.';

  @override
  String get recalculate_heights => 'Recalculer les altitudes';

  @override
  String get recalculate_heights_description =>
      'Remplacer les altitudes GPS enregistrées par des valeurs plus précises issues de la carte.';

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
      'Impossible d\'ajuster la trace. Vérifiez votre connexion et réessayez.';

  @override
  String get save => 'Sauvegarder';

  @override
  String get save_track => 'Enregistrer la trace';

  @override
  String get search => 'Rechercher';

  @override
  String get search_for_trails_places =>
      'Rechercher un itinéraire, une liste ou un lieu';

  @override
  String get select_date => 'Sélectionner une date';

  @override
  String get settings => 'Paramètres';

  @override
  String get settings_notification_comment_mention =>
      'Quelqu’un vous a mentionné dans un commentaire';

  @override
  String get settings_notification_list_share =>
      'Quelqu\'un a partagé une liste avec vous';

  @override
  String get settings_notification_new_follower => 'Vous avez un nouvel abonné';

  @override
  String get settings_notification_summit_log_create =>
      'Quelqu\'un a créé un compte rendu de sortie sur votre itinéraire';

  @override
  String get settings_notification_summit_log_mention =>
      'Quelqu’un vous a mentionné dans un compte rendu de sortie';

  @override
  String get settings_notification_trail_comment =>
      'Quelqu\'un a commenté votre itinéraire';

  @override
  String get settings_notification_trail_like =>
      'Quelqu\'un a aimé votre itinéraire';

  @override
  String get settings_notification_trail_mention =>
      'Quelqu’un vous a mentionné dans un itinéraire';

  @override
  String get settings_notification_trail_share =>
      'Quelqu\'un a partagé un itinéraire avec vous';

  @override
  String get settings_privacy_account_private =>
      'Vous seul pouvez voir votre profil. Vous n\'apparaîtrez pas dans les résultats de recherche. Les autres utilisateurs ne pourront pas vous suivre ni partager d\'itinéraire avec vous. Vous pourrez tout de même publier des itinéraires ou des listes.';

  @override
  String get settings_privacy_account_public =>
      'Tout le monde peut voir votre profil. Vous apparaîtrez dans les résultats de recherche. Les autres utilisateurs pourront vous suivre et partager des itinéraires avec vous.';

  @override
  String get settings_privacy_lists_private =>
      'Vos listes sont privées par défaut. Personne d\'autre que vous ne peut les voir. Vous pouvez modifier ce paramètre à tout moment pour les listes individuelles.';

  @override
  String get settings_privacy_lists_public =>
      'Vos listes sont publiques par défaut. Tout le monde peut les voir. Vous pouvez modifier ce paramètre à tout moment pour les listes individuelles.';

  @override
  String get settings_privacy_trails_private =>
      'Vos itinéraires sont privés par défaut. Personne d\'autre que vous ne peut les voir. Vous pouvez modifier ce paramètre à tout moment pour les itinéraires individuels.';

  @override
  String get settings_privacy_trails_public =>
      'Vos itinéraires sont publics par défaut. Tout le monde peut les voir. Vous pouvez modifier ce paramètre à tout moment pour les itinéraires individuels.';

  @override
  String get share => 'Partager';

  @override
  String get share_profile => 'Partager le profil';

  @override
  String get shared => 'Partagé';

  @override
  String get shortcut_new_trail => 'Nouvel itinéraire';

  @override
  String get show_on_map => 'Voir sur la carte';

  @override
  String signout_unsynced_warning(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Vous avez $count itinéraires pas encore envoyés. La déconnexion ne les supprimera pas : vous les retrouverez à votre prochaine connexion, mais ils ne seront pas envoyés d\'ici là.',
      one: 'Vous avez 1 itinéraire pas encore envoyé. La déconnexion ne le supprimera pas : vous le retrouverez à votre prochaine connexion, mais il ne sera pas envoyé d\'ici là.',
    );
    return '$_temp0';
  }

  @override
  String get slogan => 'Vos itinéraires. Vos données. Votre serveur.';

  @override
  String get sort => 'Trier';

  @override
  String get speed => 'Vitesse';

  @override
  String get start => 'Départ';

  @override
  String get subcategories => 'Sous-catégories';

  @override
  String get summit_book => 'Carnet de sorties';

  @override
  String get sync_discard_draft_confirm =>
      'Souhaitez-vous supprimer cet enregistrement ? Il n\'a été envoyé nulle part.';

  @override
  String get sync_draft => 'Brouillon';

  @override
  String get sync_failed => 'Échec de l\'envoi · Appuyez pour réessayer';

  @override
  String get sync_pending => 'En attente d\'envoi';

  @override
  String get sync_section_failed_body => 'L\'envoi n\'a pas abouti. Réessayez.';

  @override
  String get sync_section_pending_online_body =>
      'Envoi automatique dans un instant.';

  @override
  String get sync_section_uploading_body =>
      'Envoi de cet itinéraire vers votre serveur.';

  @override
  String get sync_section_draft_body =>
      'Cet enregistrement se trouve uniquement sur cet appareil.';

  @override
  String get sync_section_draft_title => 'Pas encore envoyé';

  @override
  String get sync_section_failed_title => 'Échec de l\'envoi';

  @override
  String get sync_section_pending_offline_body =>
      'Envoi dès que vous serez de nouveau en ligne';

  @override
  String get sync_section_retry => 'Réessayer';

  @override
  String get sync_section_upload => 'Envoyer';

  @override
  String get sync_section_upload_now => 'Envoyer maintenant';

  @override
  String get sync_uploading => 'Envoi en cours…';

  @override
  String get tags => 'Étiquettes';

  @override
  String get theme_dark => 'Sombre';

  @override
  String get theme_light => 'Clair';

  @override
  String get theme_system => 'Suivre le système';

  @override
  String get time_in_motion => 'Temps en mouvement';

  @override
  String trail(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Itinéraires',
      one: 'Itinéraire',
    );
    return '$_temp0';
  }

  @override
  String get trail_saved_successfully => 'Itinéraire enregistré';

  @override
  String get trail_not_on_this_device =>
      'Cet itinéraire n\'est plus sur cet appareil.';

  @override
  String get trail_uploaded_reopen_to_edit =>
      'L\'envoi de cet itinéraire est terminé. Rouvrez-le depuis vos itinéraires pour continuer à le modifier.';

  @override
  String get some_waypoints_failed_to_save =>
      'Itinéraire enregistré, mais certains points de passage n\'ont pas pu l\'être';

  @override
  String get units => 'Unités';

  @override
  String get update_elevation_with_terrain_data =>
      'Mettre à jour l\'altitude avec les données de terrain';

  @override
  String get users => 'Utilisateurs';

  @override
  String get username => 'Nom d\'utilisateur';

  @override
  String get username_not_unique =>
      'Ce nom d\'utilisateur est déjà pris. Veuillez en essayer un autre.';

  @override
  String get visibilty_status => 'État de visibilité';

  @override
  String get web => 'App and web';

  @override
  String waypoints(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Points de passage',
      one: 'Point de passage',
    );
    return '$_temp0';
  }

  @override
  String get welcome_to => 'Bienvenue sur';

  @override
  String get wrong_username_or_password =>
      'Nom d\'utilisateur ou mot de passe incorrect';

  @override
  String get oauth_provider_unavailable =>
      'Ce serveur ne propose plus ce mode de connexion.';

  @override
  String get oauth_login_rate_limited =>
      'Trop de tentatives de connexion depuis votre réseau. Réessayez dans une minute.';

  @override
  String oauth_login_rate_limited_seconds(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: '$seconds secondes',
      one: '1 seconde',
    );
    return 'Trop de tentatives de connexion depuis votre réseau. Réessayez dans $_temp0.';
  }

  @override
  String get oauth_login_server_unavailable =>
      'Le serveur est temporairement indisponible. Réessayez de vous connecter plus tard.';

  @override
  String get oauth_login_rejected =>
      'Le serveur n\'a pas pu lancer cette connexion. Réessayez, puis mettez l\'application à jour si le problème persiste.';

  @override
  String get server_incompatible_title => 'Serveur non pris en charge';

  @override
  String get server_incompatible =>
      'Ce serveur utilise une version de wanderer que l\'application ne prend pas en charge. La connexion sera possible une fois qu\'il aura été mis à jour.';

  @override
  String server_incompatible_version(String version) {
    return 'Version du serveur : $version';
  }

  @override
  String get server_incompatible_docs => 'Comment mettre à jour le serveur';

  @override
  String get you_have_arrived => 'Vous êtes arrivé';

  @override
  String get settings_categories_confirm_disable_title =>
      'Masquer cette catégorie ?';

  @override
  String get settings_categories_confirm_disable_subcategory_title =>
      'Masquer cette sous-catégorie ?';

  @override
  String settings_categories_confirm_disable_body(int count) {
    return '$count de vos itinéraires utilisent cette catégorie. Ils resteront publiés, mais ce filtre sera masqué.';
  }

  @override
  String get settings_categories_confirm_view_trails => 'Voir les itinéraires';

  @override
  String get settings_categories_confirm_disable_confirm =>
      'Masquer quand même';

  @override
  String get settings_categories_empty_title => 'Aucune sous-catégorie';

  @override
  String get settings_categories_empty_body =>
      'Cette catégorie n\'a aucune sous-catégorie à configurer.';

  @override
  String get settings_categories_reorder_hint =>
      'Les catégories déterminent les types d\'itinéraires que vous voyez et leur ordre. Désactivez-en une pour la masquer des filtres : vos itinéraires restent publiés, ils n\'apparaîtront simplement plus sous cette catégorie. Appuyez sur une catégorie pour gérer ses sous-catégories une par une.\n\nPour changer l\'ordre, appuyez longuement sur une ligne, puis faites-la glisser vers sa nouvelle position. L\'ordre défini ici s\'applique partout où les catégories sont affichées.';

  @override
  String get something_went_wrong => 'Une erreur s\'est produite';

  @override
  String get technical_details => 'Détails techniques';

  @override
  String get link => 'Lien';

  @override
  String get url => 'URL';

  @override
  String get open_in_new_tab => 'Ouvrir dans un nouvel onglet';

  @override
  String get remove => 'Retirer';

  @override
  String get remove_download_confirm_body =>
      'Cette action supprime la copie téléchargée sur cet appareil. L\'itinéraire lui-même n\'est pas supprimé : vous devrez le télécharger à nouveau pour l\'utiliser hors ligne.';

  @override
  String get apply => 'Appliquer';

  @override
  String get add_at_least_2_anchors_hint =>
      'Ajoutez au moins 2 points d\'ancrage pour voir le profil altimétrique.';

  @override
  String get reverse_direction => 'Inverser la direction';

  @override
  String get delete_all => 'Tout supprimer';

  @override
  String get auto_routing => 'Routage automatique';

  @override
  String get auto_routing_hint =>
      'Suivre automatiquement les routes et les chemins entre les points d\'ancrage.';

  @override
  String get travel_profile => 'Mode de déplacement';

  @override
  String get no_elevation_data => 'Aucune donnée d\'altitude';

  @override
  String get available_offline => 'Disponible hors ligne';

  @override
  String get no_lists_found => 'Aucune liste trouvée';

  @override
  String get search_lists => 'Rechercher des listes…';

  @override
  String get search_for_a_location => 'Rechercher un lieu';

  @override
  String no_results_for_query(String query) {
    return 'Aucun résultat pour « $query »';
  }

  @override
  String get filter => 'Filtrer';

  @override
  String get no_bio_yet => 'Pas encore de description.';

  @override
  String get show_more => 'Afficher plus';

  @override
  String get show_less => 'Afficher moins';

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
  String get profile_feed_empty_own => 'Vous n’avez encore aucune activité.';

  @override
  String profile_feed_empty_other(String username) {
    return '$username n’a encore aucune activité.';
  }

  @override
  String get find_people => 'Trouver des personnes';

  @override
  String get profile_trails_empty_other_title =>
      'Aucun itinéraire public pour l\'instant';

  @override
  String profile_trails_empty_other_body(String username) {
    return 'Les itinéraires que $username rend publics apparaîtront ici.';
  }

  @override
  String get profile_lists_empty_own_title => 'Aucune liste pour l\'instant';

  @override
  String get profile_lists_empty_own_body =>
      'Lists group trails into collections, like a multi-day trek or your local favorites. Tap the plus button to create one.';

  @override
  String get profile_lists_empty_other_title =>
      'Aucune liste publique pour l\'instant';

  @override
  String profile_lists_empty_other_body(String username) {
    return 'Les listes que $username rend publiques apparaîtront ici.';
  }

  @override
  String get profile_following_empty_title =>
      'Aucun abonnement pour l\'instant';

  @override
  String get profile_following_empty_own_body =>
      'Suivez des personnes pour rester au courant de leurs derniers itinéraires publics, y compris sur d\'autres instances.';

  @override
  String profile_following_empty_other_body(String username) {
    return 'Les comptes suivis par $username apparaîtront ici.';
  }

  @override
  String get profile_followers_empty_title => 'Aucun abonné pour l\'instant';

  @override
  String get profile_followers_empty_own_body =>
      'Les personnes qui vous suivent apparaîtront ici et resteront au courant de vos derniers itinéraires publics.';

  @override
  String profile_followers_empty_other_body(String username) {
    return 'Les personnes qui suivent $username apparaîtront ici.';
  }

  @override
  String get library_empty_title => 'Aucun itinéraire téléchargé';

  @override
  String get library_empty_body =>
      'Les itinéraires que vous téléchargez sont conservés ici pour que vous puissiez les ouvrir hors ligne.';

  @override
  String get library_empty_search_body =>
      'Essayez un autre terme de recherche ou effacez vos filtres.';

  @override
  String get search_location => 'Rechercher un lieu';

  @override
  String no_servers_match_query(String query) {
    return 'Aucun serveur ne correspond à « $query »';
  }

  @override
  String get use_custom_url_instead => 'Utiliser plutôt une URL personnalisée';

  @override
  String get reset_elevation_data => 'Réinitialiser les données d\'altitude';

  @override
  String get select_instance => 'Sélectionner une instance';

  @override
  String get enter_server_url_hint =>
      'Saisissez l\'URL du serveur (ex. : wanderer.to)';

  @override
  String get last_used => 'Dernière utilisation';

  @override
  String get community_instances => 'Instances de la communauté';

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
  String get search_library => 'Rechercher dans la bibliothèque…';

  @override
  String language_and_units(String language, String units) {
    return '$language et $units';
  }

  @override
  String get edit_route => 'Modifier l\'itinéraire';

  @override
  String get undo => 'Annuler';

  @override
  String get redo => 'Rétablir';

  @override
  String get bold => 'Gras';

  @override
  String get italic => 'Italique';

  @override
  String get underline => 'Souligné';

  @override
  String get bullet_list => 'Liste à puces';

  @override
  String get mention_someone => 'Mention someone';

  @override
  String get ordered_list => 'Liste numérotée';

  @override
  String get blockquote => 'Citation';

  @override
  String library_drafts(int n) {
    return 'Drafts ($n)';
  }

  @override
  String get library_empty_drafts_search_body => 'Try a different search term.';

  @override
  String get library_downloads => 'Downloaded';

  @override
  String get library => 'Bibliothèque';

  @override
  String get settings_offline_regions_title => 'Cartes et régions hors ligne';

  @override
  String get regions_search_hint => 'Rechercher des régions';

  @override
  String get regions_dem_toggle_label =>
      'Télécharger les données d\'altitude (MNT)';

  @override
  String get regions_dem_toggle_caption =>
      'Ajoute l\'ombrage du relief ; augmente la taille du téléchargement';

  @override
  String get regions_update_available => 'Mise à jour disponible';

  @override
  String get regions_update_action => 'Mettre à jour';

  @override
  String get regions_retry => 'Réessayer';

  @override
  String get regions_not_yet_available => 'Pas encore disponible';

  @override
  String get regions_build_failed => 'Échec de la génération';

  @override
  String regions_delete_confirm_title(String name) {
    return 'Supprimer $name ?';
  }

  @override
  String get regions_delete_confirm_body =>
      'Cette action supprime la carte et les données d\'altitude téléchargées pour cette région. Vous devrez les télécharger à nouveau pour les utiliser hors ligne.';

  @override
  String get regions_delete_confirm_action => 'Supprimer';

  @override
  String regions_disk_usage_summary(String size, num count) {
    return '$size utilisés pour $count région(s) téléchargée(s)';
  }

  @override
  String get regions_empty_search_title => 'Aucune région correspondante';

  @override
  String get regions_empty_search_body =>
      'Essayez un autre terme de recherche.';

  @override
  String get regions_empty_catalog_title =>
      'Aucune région hors ligne disponible';

  @override
  String get regions_empty_catalog_body =>
      'Demandez à l\'administrateur de votre instance Wanderer de configurer des régions à télécharger.';

  @override
  String get regions_vector_tile_title => 'Carte vectorielle';

  @override
  String get regions_dem_tile_title => 'Données d\'altitude';

  @override
  String get regions_download_failed => 'Échec du téléchargement';

  @override
  String get regions_dem_locked_subtitle =>
      'Téléchargez d\'abord les données de la carte';

  @override
  String get regions_offline_unavailable_title =>
      'Impossible de charger les régions';

  @override
  String get regions_offline_unavailable_body =>
      'Connectez-vous à Internet pour parcourir et gérer les régions à télécharger.';

  @override
  String get regions_map_geometry_failed =>
      'Impossible de charger le contour de la région';

  @override
  String get regions_map_back_label => 'Retour aux régions';

  @override
  String regions_group_expand_label(String name) {
    return 'Déplier $name';
  }

  @override
  String regions_group_collapse_label(String name) {
    return 'Replier $name';
  }

  @override
  String get offline_title => 'Vous êtes hors ligne';

  @override
  String get offline_try_again => 'Réessayer';

  @override
  String get offline_map_body =>
      'Connectez-vous à Internet pour charger la carte. Les itinéraires téléchargés restent disponibles.';

  @override
  String get offline_list_body =>
      'Connectez-vous à Internet pour charger les listes.';

  @override
  String get offline_profile_body =>
      'Connectez-vous à Internet pour charger votre profil complet.';

  @override
  String get offline_settings_banner =>
      'Vous êtes hors ligne. Les paramètres sont en lecture seule jusqu\'à votre reconnexion.';

  @override
  String get offline_action_unavailable =>
      'Vous êtes hors ligne. Réessayez une fois de nouveau en ligne.';

  @override
  String get offline_categories_body =>
      'Connectez-vous à Internet pour gérer les catégories.';

  @override
  String get offline_trail_search_body =>
      'Connectez-vous à Internet pour rechercher des itinéraires. Les itinéraires téléchargés restent disponibles.';

  @override
  String get selected_location => 'Lieu sélectionné';

  @override
  String distance_from_your_location(String distance) {
    return 'À $distance de votre position';
  }

  @override
  String get plan_route_from_here => 'Planifier un itinéraire depuis ici';

  @override
  String get recent_searches => 'Recherches récentes';

  @override
  String get clear_search_history => 'Effacer l\'historique de recherche';

  @override
  String get clear_search_history_confirm =>
      'Supprimer toutes les recherches récentes ?';

  @override
  String get destination => 'Destination';

  @override
  String get show_track => 'Afficher l\'itinéraire';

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
  String get off_route_title => 'Vous avez quitté l\'itinéraire';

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
    return 'Dans $count mètres : $instruction';
  }

  @override
  String spoken_turn_feet(int count, String instruction) {
    return 'Dans $count pieds : $instruction';
  }

  @override
  String spoken_then_meters(int count, String instruction) {
    return 'Puis, après $count mètres : $instruction';
  }

  @override
  String spoken_then_feet(int count, String instruction) {
    return 'Puis, après $count pieds : $instruction';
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
  String get spoken_start => 'C\'est parti';

  @override
  String get spoken_arrival => 'Itinéraire terminé';
}
