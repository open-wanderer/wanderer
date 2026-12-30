import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_ca.dart';
import 'app_localizations_cs.dart';
import 'app_localizations_de.dart';
import 'app_localizations_en.dart';
import 'app_localizations_es.dart';
import 'app_localizations_eu.dart';
import 'app_localizations_fr.dart';
import 'app_localizations_hu.dart';
import 'app_localizations_it.dart';
import 'app_localizations_nl.dart';
import 'app_localizations_no.dart';
import 'app_localizations_pl.dart';
import 'app_localizations_pt.dart';
import 'app_localizations_ru.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'i18n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('ca'),
    Locale('cs'),
    Locale('de'),
    Locale('en'),
    Locale('es'),
    Locale('eu'),
    Locale('fr'),
    Locale('hu'),
    Locale('it'),
    Locale('nl'),
    Locale('no'),
    Locale('pl'),
    Locale('pt'),
    Locale('ru'),
    Locale('zh'),
  ];

  /// Standalone heading used in three places: the 'About' tab on the trail detail panel (about the trail), prefixed to a username as 'About <username>' on the account screen, and the settings entry and title of the screen about the app itself. Needs to read as a section heading in all of them.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get about;

  /// About screen: link to the wanderer changelog website.
  ///
  /// In en, this message translates to:
  /// **'What\'s new'**
  String get about_changelog;

  /// About screen: subtitle under the 'Discord' link.
  ///
  /// In en, this message translates to:
  /// **'Chat with the community'**
  String get about_discord_subtitle;

  /// About screen: subtitle under the 'GitHub' link.
  ///
  /// In en, this message translates to:
  /// **'Source code, issues and contributions'**
  String get about_github_subtitle;

  /// About screen: link to wanderer's own license on GitHub. Singular, as opposed to 'about_licenses' (the libraries' licenses).
  ///
  /// In en, this message translates to:
  /// **'License'**
  String get about_license;

  /// About screen: opens the list of licenses of the libraries the app uses.
  ///
  /// In en, this message translates to:
  /// **'Open source licenses'**
  String get about_licenses;

  /// About screen: link to the privacy policy website.
  ///
  /// In en, this message translates to:
  /// **'Privacy policy'**
  String get about_privacy_policy;

  /// About screen: opens the app bug report form on GitHub.
  ///
  /// In en, this message translates to:
  /// **'Report a bug'**
  String get about_report_bug;

  /// About screen: the installed app version below the logo. {version} is e.g. '0.1.0 (10)', the number in brackets being the build.
  ///
  /// In en, this message translates to:
  /// **'Version {version}'**
  String about_version(String version);

  /// No description provided for @appearance.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get appearance;

  /// No description provided for @account.
  ///
  /// In en, this message translates to:
  /// **'Account'**
  String get account;

  /// No description provided for @account_delete_confirm.
  ///
  /// In en, this message translates to:
  /// **'You are about to delete your account. All your trails will also be deleted. Do you want to proceed?'**
  String get account_delete_confirm;

  /// No description provided for @account_privacy.
  ///
  /// In en, this message translates to:
  /// **'Account privacy'**
  String get account_privacy;

  /// No description provided for @add_bio.
  ///
  /// In en, this message translates to:
  /// **'Add Bio'**
  String get add_bio;

  /// No description provided for @bio_saved_successfully.
  ///
  /// In en, this message translates to:
  /// **'Bio saved successfully'**
  String get bio_saved_successfully;

  /// No description provided for @add_waypoint.
  ///
  /// In en, this message translates to:
  /// **'Add Waypoint'**
  String get add_waypoint;

  /// Used two ways. (1) Label above the date picker that filters for trails dated after the chosen day. (2) Prefixed to a distance on the waypoint sheet as 'After 2.4 km', meaning how far along the trail the waypoint sits. Pick wording that works for both a date and a distance.
  ///
  /// In en, this message translates to:
  /// **'After'**
  String get after;

  /// Filter chip in global search meaning 'all result categories' (trails, lists, places and users together), as opposed to one specific category.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get all;

  /// No description provided for @altitude.
  ///
  /// In en, this message translates to:
  /// **'Altitude'**
  String get altitude;

  /// Noun. Heading and input placeholder for the filter that narrows trails to a specific author's username.
  ///
  /// In en, this message translates to:
  /// **'Author'**
  String get author;

  /// No description provided for @average_speed.
  ///
  /// In en, this message translates to:
  /// **'Avg. Speed'**
  String get average_speed;

  /// No description provided for @background_location_body.
  ///
  /// In en, this message translates to:
  /// **'wanderer collects location data in the background so your trail keeps recording when the screen is off or the app is closed. Your recorded track stays on your device until you choose to save the trail.\n\nAndroid only offers this in system settings: open Permissions → Location and choose \"Allow all the time\".'**
  String get background_location_body;

  /// No description provided for @background_location_confirm.
  ///
  /// In en, this message translates to:
  /// **'Open settings'**
  String get background_location_confirm;

  /// No description provided for @background_location_title.
  ///
  /// In en, this message translates to:
  /// **'Keep recording in the background'**
  String get background_location_title;

  /// No description provided for @basic_info.
  ///
  /// In en, this message translates to:
  /// **'Basic Info'**
  String get basic_info;

  /// Label above the date picker that filters for trails dated before the chosen day. Pairs with the 'after' string.
  ///
  /// In en, this message translates to:
  /// **'Before'**
  String get before;

  /// Byline preposition, rendered lowercase and immediately followed by a username: 'by alice'. Appears on trail cards, list cards and summit log entries. Not the standalone word 'by' in any other sense.
  ///
  /// In en, this message translates to:
  /// **'by'**
  String get by;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @discard.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get discard;

  /// No description provided for @discard_trail_confirm.
  ///
  /// In en, this message translates to:
  /// **'Discard this trail and its changes?'**
  String get discard_trail_confirm;

  /// No description provided for @card.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1 {Card} other {Cards}}'**
  String card(num n);

  /// No description provided for @categories.
  ///
  /// In en, this message translates to:
  /// **'Categories'**
  String get categories;

  /// No description provided for @category.
  ///
  /// In en, this message translates to:
  /// **'Category'**
  String get category;

  /// No description provided for @change_email.
  ///
  /// In en, this message translates to:
  /// **'Change email'**
  String get change_email;

  /// No description provided for @change_password.
  ///
  /// In en, this message translates to:
  /// **'Change password'**
  String get change_password;

  /// No description provided for @clear_all.
  ///
  /// In en, this message translates to:
  /// **'Clear all'**
  String get clear_all;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @comment.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1 {Comment} other {Comments}}'**
  String comment(num n);

  /// No description provided for @completed.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get completed;

  /// No description provided for @completion_status.
  ///
  /// In en, this message translates to:
  /// **'Completion Status'**
  String get completion_status;

  /// No description provided for @confirm_deletion.
  ///
  /// In en, this message translates to:
  /// **'Confirm Deletion'**
  String get confirm_deletion;

  /// No description provided for @couldnt_start_navigation.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t start navigation. Check your connection and try again.'**
  String get couldnt_start_navigation;

  /// No description provided for @location_services_disabled.
  ///
  /// In en, this message translates to:
  /// **'Location services are disabled. Please enable GPS to use navigation.'**
  String get location_services_disabled;

  /// No description provided for @location_permission_denied.
  ///
  /// In en, this message translates to:
  /// **'Location permission is required for navigation.'**
  String get location_permission_denied;

  /// No description provided for @location_permission_permanently_denied.
  ///
  /// In en, this message translates to:
  /// **'Location permission is permanently denied. Please enable it in Settings.'**
  String get location_permission_permanently_denied;

  /// No description provided for @location_unavailable.
  ///
  /// In en, this message translates to:
  /// **'Unable to determine your location. Please try again.'**
  String get location_unavailable;

  /// No description provided for @copy_link.
  ///
  /// In en, this message translates to:
  /// **'Copy Link'**
  String get copy_link;

  /// No description provided for @create_waypoint.
  ///
  /// In en, this message translates to:
  /// **'Create waypoint'**
  String get create_waypoint;

  /// No description provided for @creation_date.
  ///
  /// In en, this message translates to:
  /// **'Creation date'**
  String get creation_date;

  /// No description provided for @current_password.
  ///
  /// In en, this message translates to:
  /// **'Current password'**
  String get current_password;

  /// No description provided for @danger_zone.
  ///
  /// In en, this message translates to:
  /// **'Danger zone'**
  String get danger_zone;

  /// Noun. Used as a sort option ('sort trails by date'), as the heading of the date-range filter sheet, and as the label of the date field in the trail form. A single neutral noun is needed for all three.
  ///
  /// In en, this message translates to:
  /// **'Date'**
  String get date;

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @not_now.
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get not_now;

  /// Verb. Menu action that opens a downloaded trail from the library. Not the adjective 'open' and not the opposite of 'closed'.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get open;

  /// No description provided for @delete_account.
  ///
  /// In en, this message translates to:
  /// **'Delete Account'**
  String get delete_account;

  /// No description provided for @delete_trail_confirm.
  ///
  /// In en, this message translates to:
  /// **'Do you really want to delete this trail? This action cannot be undone.'**
  String get delete_trail_confirm;

  /// No description provided for @delete_blocked_while_uploading.
  ///
  /// In en, this message translates to:
  /// **'This trail is uploading right now. Wait for the upload to finish, then try again.'**
  String get delete_blocked_while_uploading;

  /// No description provided for @delete_unsynced_trail_confirm.
  ///
  /// In en, this message translates to:
  /// **'Delete this trail? It hasn\'t been uploaded yet, so this can\'t be undone.'**
  String get delete_unsynced_trail_confirm;

  /// No description provided for @delete_needs_connection.
  ///
  /// In en, this message translates to:
  /// **'This trail is already on the server. Connect to the internet to delete it.'**
  String get delete_needs_connection;

  /// No description provided for @description.
  ///
  /// In en, this message translates to:
  /// **'Description'**
  String get description;

  /// No description provided for @difficult.
  ///
  /// In en, this message translates to:
  /// **'Difficult'**
  String get difficult;

  /// No description provided for @difficulty.
  ///
  /// In en, this message translates to:
  /// **'Difficulty'**
  String get difficulty;

  /// No description provided for @directions.
  ///
  /// In en, this message translates to:
  /// **'Directions'**
  String get directions;

  /// No description provided for @distance.
  ///
  /// In en, this message translates to:
  /// **'Distance'**
  String get distance;

  /// No description provided for @download.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get download;

  /// No description provided for @duration.
  ///
  /// In en, this message translates to:
  /// **'Duration'**
  String get duration;

  /// No description provided for @easy.
  ///
  /// In en, this message translates to:
  /// **'Easy'**
  String get easy;

  /// No description provided for @edit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get edit;

  /// No description provided for @edit_needs_connection.
  ///
  /// In en, this message translates to:
  /// **'Editing works on the server copy of this trail. Connect to the internet to edit it.'**
  String get edit_needs_connection;

  /// No description provided for @edit_waypoint.
  ///
  /// In en, this message translates to:
  /// **'Edit Waypoint'**
  String get edit_waypoint;

  /// Adjective appended in parentheses after a comment's timestamp to mark that the comment was changed after posting: '2 hours ago (edited)'. Rendered lowercase.
  ///
  /// In en, this message translates to:
  /// **'edited'**
  String get edited;

  /// No description provided for @elevation_gain.
  ///
  /// In en, this message translates to:
  /// **'Elevation Gain'**
  String get elevation_gain;

  /// No description provided for @elevation_loss.
  ///
  /// In en, this message translates to:
  /// **'Elevation Loss'**
  String get elevation_loss;

  /// Toast after choosing 'Update elevation with terrain data' from the trail or summit log menu when the server has no terrain data for the track. The correction was refused and nothing was changed.
  ///
  /// In en, this message translates to:
  /// **'There is no usable terrain data for this track. Nothing was changed.'**
  String get elevation_no_terrain_data;

  /// No description provided for @elevation_profile.
  ///
  /// In en, this message translates to:
  /// **'Elevation Profile'**
  String get elevation_profile;

  /// Toast when changing the elevation of a trail or summit log from its menu failed for any reason other than missing terrain data. Nothing was changed.
  ///
  /// In en, this message translates to:
  /// **'The elevation could not be updated. Nothing was changed.'**
  String get elevation_update_failed;

  /// Success toast after the trail or summit log menu switched the stored elevation gain and loss to terrain data or back to the file's heights.
  ///
  /// In en, this message translates to:
  /// **'Elevation updated'**
  String get elevation_updated;

  /// No description provided for @email.
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get email;

  /// No description provided for @email_not_unique.
  ///
  /// In en, this message translates to:
  /// **'This email address is already in use.'**
  String get email_not_unique;

  /// No description provided for @email_updated.
  ///
  /// In en, this message translates to:
  /// **'Email updated'**
  String get email_updated;

  /// No description provided for @error_deleting_trail.
  ///
  /// In en, this message translates to:
  /// **'Error deleting trail'**
  String get error_deleting_trail;

  /// No description provided for @error_reading_file.
  ///
  /// In en, this message translates to:
  /// **'Error reading file'**
  String get error_reading_file;

  /// No description provided for @error_saving_settings.
  ///
  /// In en, this message translates to:
  /// **'Error saving settings'**
  String get error_saving_settings;

  /// No description provided for @error_saving_trail.
  ///
  /// In en, this message translates to:
  /// **'Error saving trail'**
  String get error_saving_trail;

  /// No description provided for @error_updating_password.
  ///
  /// In en, this message translates to:
  /// **'Error updating password'**
  String get error_updating_password;

  /// No description provided for @explore.
  ///
  /// In en, this message translates to:
  /// **'Explore'**
  String get explore;

  /// No description provided for @exit_navigation.
  ///
  /// In en, this message translates to:
  /// **'Exit'**
  String get exit_navigation;

  /// No description provided for @stop_navigation_confirm.
  ///
  /// In en, this message translates to:
  /// **'Stop navigation and return to the trail?'**
  String get stop_navigation_confirm;

  /// No description provided for @stop_recording.
  ///
  /// In en, this message translates to:
  /// **'Stop recording'**
  String get stop_recording;

  /// No description provided for @stop_recording_confirm.
  ///
  /// In en, this message translates to:
  /// **'Stop recording?'**
  String get stop_recording_confirm;

  /// No description provided for @search_this_area.
  ///
  /// In en, this message translates to:
  /// **'Search this area'**
  String get search_this_area;

  /// Hint above the category chips on the trail filter screen. A long press removes a category from the selection.
  ///
  /// In en, this message translates to:
  /// **'Press and hold to deselect a category'**
  String get filter_category_deselect_hint;

  /// No description provided for @filter_tags.
  ///
  /// In en, this message translates to:
  /// **'Filter tags'**
  String get filter_tags;

  /// No description provided for @filter_trails.
  ///
  /// In en, this message translates to:
  /// **'Filter trails'**
  String get filter_trails;

  /// Used two ways. (1) Noun: label of the last row in the trail's waypoint timeline, marking the end of the trail. (2) Tooltip on the route planner's confirm action, meaning 'finish planning this route'. Prefer wording that carries both, or the noun sense if it must be one.
  ///
  /// In en, this message translates to:
  /// **'Finish'**
  String get finish;

  /// No description provided for @finish_disabled_hint.
  ///
  /// In en, this message translates to:
  /// **'Add at least 2 anchors to finish your route.'**
  String get finish_disabled_hint;

  /// No description provided for @follow.
  ///
  /// In en, this message translates to:
  /// **'Follow'**
  String get follow;

  /// No description provided for @followers.
  ///
  /// In en, this message translates to:
  /// **'Followers'**
  String get followers;

  /// No description provided for @following.
  ///
  /// In en, this message translates to:
  /// **'Following'**
  String get following;

  /// No description provided for @from_photos.
  ///
  /// In en, this message translates to:
  /// **'From Photos'**
  String get from_photos;

  /// Shown when the server rejects a GPX file with the validation_gpx_malformed code, for example while importing a file or saving a trail.
  ///
  /// In en, this message translates to:
  /// **'The GPX file could not be read.'**
  String get gpx_error_malformed;

  /// Shown when the server rejects a GPX file with the validation_gpx_too_complex code, for example while importing a file or saving a trail.
  ///
  /// In en, this message translates to:
  /// **'The GPX track is too complex to process.'**
  String get gpx_error_too_complex;

  /// Shown when the server rejects a GPX file with the validation_gpx_too_large code, for example while importing a file or saving a trail.
  ///
  /// In en, this message translates to:
  /// **'The GPX file is too large.'**
  String get gpx_error_too_large;

  /// Shown when the server rejects a GPX file with the validation_gpx_truncated code, for example while importing a file or saving a trail.
  ///
  /// In en, this message translates to:
  /// **'The GPX file is incomplete. Export it again and try once more.'**
  String get gpx_error_truncated;

  /// No description provided for @help.
  ///
  /// In en, this message translates to:
  /// **'Help'**
  String get help;

  /// No description provided for @hiking.
  ///
  /// In en, this message translates to:
  /// **'Hiking'**
  String get hiking;

  /// No description provided for @home.
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get home;

  /// Noun. Label of the icon picker field in the waypoint form — which symbol to show for this waypoint on the map.
  ///
  /// In en, this message translates to:
  /// **'Icon'**
  String get icon;

  /// No description provided for @imperial.
  ///
  /// In en, this message translates to:
  /// **'Imperial'**
  String get imperial;

  /// No description provided for @joined.
  ///
  /// In en, this message translates to:
  /// **'Joined'**
  String get joined;

  /// No description provided for @language.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// No description provided for @latitude.
  ///
  /// In en, this message translates to:
  /// **'Latitude'**
  String get latitude;

  /// No description provided for @like_status.
  ///
  /// In en, this message translates to:
  /// **'Like Status'**
  String get like_status;

  /// Adjective. Filter toggle that narrows the list to trails you have liked.
  ///
  /// In en, this message translates to:
  /// **'Liked'**
  String get liked;

  /// No description provided for @likes.
  ///
  /// In en, this message translates to:
  /// **'Likes'**
  String get likes;

  /// No description provided for @list.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1 {List} other {Lists}}'**
  String list(num n);

  /// No description provided for @location.
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get location;

  /// No description provided for @locations.
  ///
  /// In en, this message translates to:
  /// **'Locations'**
  String get locations;

  /// No description provided for @center_on_my_location.
  ///
  /// In en, this message translates to:
  /// **'Center on my location'**
  String get center_on_my_location;

  /// No description provided for @location_tracking_notification_title.
  ///
  /// In en, this message translates to:
  /// **'wanderer'**
  String get location_tracking_notification_title;

  /// No description provided for @location_tracking_notification_text.
  ///
  /// In en, this message translates to:
  /// **'Recording your trail'**
  String get location_tracking_notification_text;

  /// No description provided for @location_tracking_notification_text_navigating.
  ///
  /// In en, this message translates to:
  /// **'Navigating {trail}'**
  String location_tracking_notification_text_navigating(String trail);

  /// No description provided for @forgot_password.
  ///
  /// In en, this message translates to:
  /// **'Forgot your password?'**
  String get forgot_password;

  /// No description provided for @forgot_password_text.
  ///
  /// In en, this message translates to:
  /// **'We will send a link to your email address that lets you set a new password.'**
  String get forgot_password_text;

  /// No description provided for @forgot_password_send.
  ///
  /// In en, this message translates to:
  /// **'Send link'**
  String get forgot_password_send;

  /// No description provided for @forgot_password_error.
  ///
  /// In en, this message translates to:
  /// **'The email could not be requested. Check your connection and try again.'**
  String get forgot_password_error;

  /// No description provided for @forgot_password_sent_title.
  ///
  /// In en, this message translates to:
  /// **'Check your inbox'**
  String get forgot_password_sent_title;

  /// Shown after requesting a password reset. The server does not reveal whether the account exists, so this must not claim that an email was sent.
  ///
  /// In en, this message translates to:
  /// **'If there is an account for {email} on {server}, you will get an email shortly. Open the link in it to set a new password, then log in here.'**
  String forgot_password_sent_text(String email, String server);

  /// No description provided for @forgot_password_sent_hint.
  ///
  /// In en, this message translates to:
  /// **'Nothing arrived? Check your spam folder. If it is not there either, ask the administrator of your server.'**
  String get forgot_password_sent_hint;

  /// No description provided for @forgot_password_other_address.
  ///
  /// In en, this message translates to:
  /// **'Use another address'**
  String get forgot_password_other_address;

  /// No description provided for @back_to_login.
  ///
  /// In en, this message translates to:
  /// **'Back to login'**
  String get back_to_login;

  /// No description provided for @login.
  ///
  /// In en, this message translates to:
  /// **'Login'**
  String get login;

  /// No description provided for @logout.
  ///
  /// In en, this message translates to:
  /// **'Logout'**
  String get logout;

  /// No description provided for @longitude.
  ///
  /// In en, this message translates to:
  /// **'Longitude'**
  String get longitude;

  /// No description provided for @map.
  ///
  /// In en, this message translates to:
  /// **'Map'**
  String get map;

  /// No description provided for @metric.
  ///
  /// In en, this message translates to:
  /// **'Metric'**
  String get metric;

  /// No description provided for @moderate.
  ///
  /// In en, this message translates to:
  /// **'Moderate'**
  String get moderate;

  /// No description provided for @my_account.
  ///
  /// In en, this message translates to:
  /// **'My Account'**
  String get my_account;

  /// No description provided for @in_distance.
  ///
  /// In en, this message translates to:
  /// **'in {distance}'**
  String in_distance(String distance);

  /// Noun. Used as a sort option ('sort by name') and as the label of the trail name field in the trail form.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get name;

  /// No description provided for @navigate.
  ///
  /// In en, this message translates to:
  /// **'Navigate'**
  String get navigate;

  /// No description provided for @new_password.
  ///
  /// In en, this message translates to:
  /// **'New password'**
  String get new_password;

  /// No description provided for @new_password_success.
  ///
  /// In en, this message translates to:
  /// **'The new password has been set'**
  String get new_password_success;

  /// No description provided for @new_trail.
  ///
  /// In en, this message translates to:
  /// **'New Trail'**
  String get new_trail;

  /// No description provided for @trail_source_planner.
  ///
  /// In en, this message translates to:
  /// **'Open trail planner'**
  String get trail_source_planner;

  /// No description provided for @trail_source_planner_description.
  ///
  /// In en, this message translates to:
  /// **'Draw a new route on the map, waypoint by waypoint.'**
  String get trail_source_planner_description;

  /// No description provided for @trail_source_record.
  ///
  /// In en, this message translates to:
  /// **'Record trail'**
  String get trail_source_record;

  /// No description provided for @trail_source_record_description.
  ///
  /// In en, this message translates to:
  /// **'Track your live coordinates and log your journey in real-time.'**
  String get trail_source_record_description;

  /// No description provided for @trail_source_import.
  ///
  /// In en, this message translates to:
  /// **'Import file'**
  String get trail_source_import;

  /// No description provided for @trail_source_import_description.
  ///
  /// In en, this message translates to:
  /// **'Upload GPX, KML, KMZ, TCX or FIT files directly from your device storage.'**
  String get trail_source_import_description;

  /// No description provided for @trail_source_import_error.
  ///
  /// In en, this message translates to:
  /// **'Could not import file'**
  String get trail_source_import_error;

  /// Shown when the user picks a non-GPX file for import while offline. Names the formats that need a connection and points at GPX as the offline-capable alternative.
  ///
  /// In en, this message translates to:
  /// **'Only GPX files can be imported offline'**
  String get trail_source_offline_import_error;

  /// No description provided for @no_comments_so_far.
  ///
  /// In en, this message translates to:
  /// **'No comments so far'**
  String get no_comments_so_far;

  /// No description provided for @no_data.
  ///
  /// In en, this message translates to:
  /// **'No data'**
  String get no_data;

  /// No description provided for @no_description_for_now.
  ///
  /// In en, this message translates to:
  /// **'No description for now'**
  String get no_description_for_now;

  /// Option in the trail editor to leave a trail ungraded and in difficulty filters to include ungraded trails.
  ///
  /// In en, this message translates to:
  /// **'Not specified'**
  String get no_difficulty;

  /// No description provided for @no_gps_data_in_image.
  ///
  /// In en, this message translates to:
  /// **'No GPS data found in this photo.'**
  String get no_gps_data_in_image;

  /// No description provided for @no_preference.
  ///
  /// In en, this message translates to:
  /// **'No preference'**
  String get no_preference;

  /// No description provided for @no_trails_found.
  ///
  /// In en, this message translates to:
  /// **'No trails found'**
  String get no_trails_found;

  /// No description provided for @not_completed.
  ///
  /// In en, this message translates to:
  /// **'Not completed'**
  String get not_completed;

  /// No description provided for @notifications.
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get notifications;

  /// No description provided for @only_me.
  ///
  /// In en, this message translates to:
  /// **'Only me'**
  String get only_me;

  /// Divider word between the email login form and the OAuth provider buttons on the login screen.
  ///
  /// In en, this message translates to:
  /// **'or'**
  String get or;

  /// No description provided for @own_trails_empty_body.
  ///
  /// In en, this message translates to:
  /// **'Trails you record or save offline appear here, and upload automatically once you\'re back online.'**
  String get own_trails_empty_body;

  /// No description provided for @own_trails_empty_title.
  ///
  /// In en, this message translates to:
  /// **'Nothing saved yet'**
  String get own_trails_empty_title;

  /// No description provided for @own_trails_offline_banner.
  ///
  /// In en, this message translates to:
  /// **'Offline — showing only trails on this device.'**
  String get own_trails_offline_banner;

  /// Label of the profile trail count card when the count comes from local storage (unsynced captures plus downloaded trails) because the device is offline.
  ///
  /// In en, this message translates to:
  /// **'Trails (on device)'**
  String get trails_on_device;

  /// No description provided for @pause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get pause;

  /// No description provided for @password.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get password;

  /// No description provided for @password_confirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm password'**
  String get password_confirm;

  /// No description provided for @passwords_must_match.
  ///
  /// In en, this message translates to:
  /// **'Passwords must match'**
  String get passwords_must_match;

  /// No description provided for @photo_copy_failed_toast.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {Trail saved, but 1 photo couldn\'t be saved.} other {Trail saved, but {count} photos couldn\'t be saved.}}'**
  String photo_copy_failed_toast(num count);

  /// No description provided for @photos.
  ///
  /// In en, this message translates to:
  /// **'Photos & Videos'**
  String get photos;

  /// No description provided for @photos_skipped_no_gps.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {1 photo skipped — no GPS data} other {{count} photos skipped — no GPS data}}'**
  String photos_skipped_no_gps(num count);

  /// No description provided for @privacy.
  ///
  /// In en, this message translates to:
  /// **'Privacy'**
  String get privacy;

  /// No description provided for @private.
  ///
  /// In en, this message translates to:
  /// **'Private'**
  String get private;

  /// No description provided for @profile.
  ///
  /// In en, this message translates to:
  /// **'Profile'**
  String get profile;

  /// No description provided for @public.
  ///
  /// In en, this message translates to:
  /// **'Public'**
  String get public;

  /// No description provided for @reached_end_of_trail.
  ///
  /// In en, this message translates to:
  /// **'You\'ve reached the end of the trail.'**
  String get reached_end_of_trail;

  /// No description provided for @register.
  ///
  /// In en, this message translates to:
  /// **'Register'**
  String get register;

  /// No description provided for @reorder_photos_hint.
  ///
  /// In en, this message translates to:
  /// **'Long-press and drag to reorder photos.'**
  String get reorder_photos_hint;

  /// Verb. Button that clears every active filter back to its default. Not 'restart' and not 'reset password'.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get reset;

  /// No description provided for @resume.
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get resume;

  /// No description provided for @resume_navigation_prompt.
  ///
  /// In en, this message translates to:
  /// **'Resume navigation on {trail}?'**
  String resume_navigation_prompt(String trail);

  /// No description provided for @resume_recording_prompt.
  ///
  /// In en, this message translates to:
  /// **'Resume recording?'**
  String get resume_recording_prompt;

  /// No description provided for @route.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1 {Route} other {Routes}}'**
  String route(num n);

  /// No description provided for @follow_roads.
  ///
  /// In en, this message translates to:
  /// **'Follow roads'**
  String get follow_roads;

  /// No description provided for @follow_roads_description.
  ///
  /// In en, this message translates to:
  /// **'Snap the recorded path to the nearest roads and trails.'**
  String get follow_roads_description;

  /// No description provided for @follow_roads_saved_description.
  ///
  /// In en, this message translates to:
  /// **'Snap the saved track to the nearest roads and trails. Its elevation is replaced with values from the map.'**
  String get follow_roads_saved_description;

  /// No description provided for @recalculate_heights.
  ///
  /// In en, this message translates to:
  /// **'Recalculate heights'**
  String get recalculate_heights;

  /// No description provided for @recalculate_heights_description.
  ///
  /// In en, this message translates to:
  /// **'Replace recorded GPS elevation with more accurate values from the map.'**
  String get recalculate_heights_description;

  /// No description provided for @recalculate_heights_on_upload.
  ///
  /// In en, this message translates to:
  /// **'The server replaces the elevation with values from the map when the trail is uploaded.'**
  String get recalculate_heights_on_upload;

  /// No description provided for @recalculate_heights_follow_roads.
  ///
  /// In en, this message translates to:
  /// **'Always on with Follow roads: snapped points have no elevation of their own.'**
  String get recalculate_heights_follow_roads;

  /// No description provided for @trail_saved_elevation_failed.
  ///
  /// In en, this message translates to:
  /// **'Trail saved, but the elevation could not be updated.'**
  String get trail_saved_elevation_failed;

  /// No description provided for @track_transform_failed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t adjust the track. Check your connection and try again.'**
  String get track_transform_failed;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @save_track.
  ///
  /// In en, this message translates to:
  /// **'Save track'**
  String get save_track;

  /// No description provided for @search.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get search;

  /// No description provided for @search_for_trails_places.
  ///
  /// In en, this message translates to:
  /// **'Search for trails, lists, places'**
  String get search_for_trails_places;

  /// No description provided for @select_date.
  ///
  /// In en, this message translates to:
  /// **'Select date'**
  String get select_date;

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// No description provided for @settings_notification_comment_mention.
  ///
  /// In en, this message translates to:
  /// **'Someone mentioned you in a comment'**
  String get settings_notification_comment_mention;

  /// No description provided for @settings_notification_list_share.
  ///
  /// In en, this message translates to:
  /// **'Someone shared a list with you'**
  String get settings_notification_list_share;

  /// No description provided for @settings_notification_new_follower.
  ///
  /// In en, this message translates to:
  /// **'You have a new follower'**
  String get settings_notification_new_follower;

  /// No description provided for @settings_notification_summit_log_create.
  ///
  /// In en, this message translates to:
  /// **'Someone created a summit log on your trail'**
  String get settings_notification_summit_log_create;

  /// No description provided for @settings_notification_summit_log_mention.
  ///
  /// In en, this message translates to:
  /// **'Someone mentioned you in a summit log'**
  String get settings_notification_summit_log_mention;

  /// No description provided for @settings_notification_trail_comment.
  ///
  /// In en, this message translates to:
  /// **'Someone left a comment on your trail'**
  String get settings_notification_trail_comment;

  /// No description provided for @settings_notification_trail_like.
  ///
  /// In en, this message translates to:
  /// **'Someone liked your trail'**
  String get settings_notification_trail_like;

  /// No description provided for @settings_notification_trail_mention.
  ///
  /// In en, this message translates to:
  /// **'Someone mentioned you in a trail'**
  String get settings_notification_trail_mention;

  /// No description provided for @settings_notification_trail_share.
  ///
  /// In en, this message translates to:
  /// **'Someone shared a trail with you'**
  String get settings_notification_trail_share;

  /// No description provided for @settings_privacy_account_private.
  ///
  /// In en, this message translates to:
  /// **'Only you can see your profile. You will not appear in search results. Other users cannot follow you or share trails with you. You can still publish trails or lists.'**
  String get settings_privacy_account_private;

  /// No description provided for @settings_privacy_account_public.
  ///
  /// In en, this message translates to:
  /// **'Everyone can see your profile. You appear in search results. Other users can follow you and share trails with you.'**
  String get settings_privacy_account_public;

  /// No description provided for @settings_privacy_lists_private.
  ///
  /// In en, this message translates to:
  /// **'Your lists are private by default. No one except you will be able to see them. You can change this setting at any point for individual lists.'**
  String get settings_privacy_lists_private;

  /// No description provided for @settings_privacy_lists_public.
  ///
  /// In en, this message translates to:
  /// **'Your lists are public by default. Everyone will be able to see them. You can change this setting at any point for individual lists.'**
  String get settings_privacy_lists_public;

  /// No description provided for @settings_privacy_trails_private.
  ///
  /// In en, this message translates to:
  /// **'Your trails are private by default. No one except you will be able to see them. You can change this setting at any point for individual trails.'**
  String get settings_privacy_trails_private;

  /// No description provided for @settings_privacy_trails_public.
  ///
  /// In en, this message translates to:
  /// **'Your trails are public by default. Everyone will be able to see them. You can change this setting at any point for individual trails.'**
  String get settings_privacy_trails_public;

  /// No description provided for @share.
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get share;

  /// No description provided for @share_profile.
  ///
  /// In en, this message translates to:
  /// **'Share profile'**
  String get share_profile;

  /// Adjective. Filter toggle that narrows the list to trails other users have shared with you.
  ///
  /// In en, this message translates to:
  /// **'Shared'**
  String get shared;

  /// App shortcut shown when long-pressing the app icon on the home screen (Android) or Home Screen (iOS); opens the screen to plan, record or import a new trail. Keep it short: launchers truncate shortcut labels after about 10 to 25 characters.
  ///
  /// In en, this message translates to:
  /// **'New trail'**
  String get shortcut_new_trail;

  /// No description provided for @show_on_map.
  ///
  /// In en, this message translates to:
  /// **'Show on map'**
  String get show_on_map;

  /// No description provided for @signout_unsynced_warning.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {You have 1 trail not uploaded yet. Signing out won\'t delete it — it\'ll be here when you sign back in — but it won\'t upload until then.} other {You have {count} trails not uploaded yet. Signing out won\'t delete them — they\'ll be here when you sign back in — but they won\'t upload until then.}}'**
  String signout_unsynced_warning(num count);

  /// No description provided for @slogan.
  ///
  /// In en, this message translates to:
  /// **'Your trails. Your data. Your server.'**
  String get slogan;

  /// Button label that opens the sort options for a trail or list collection. Verb or noun, whichever reads better as a short button.
  ///
  /// In en, this message translates to:
  /// **'Sort'**
  String get sort;

  /// Noun. Label of the current-speed readout on the live navigation screen.
  ///
  /// In en, this message translates to:
  /// **'Speed'**
  String get speed;

  /// Noun. Label of the first row in the trail's waypoint timeline, marking the trailhead. Not the verb 'to start'.
  ///
  /// In en, this message translates to:
  /// **'Start'**
  String get start;

  /// Label for the subcategories filter section
  ///
  /// In en, this message translates to:
  /// **'Subcategories'**
  String get subcategories;

  /// No description provided for @summit_book.
  ///
  /// In en, this message translates to:
  /// **'Summit Book'**
  String get summit_book;

  /// No description provided for @sync_discard_draft_confirm.
  ///
  /// In en, this message translates to:
  /// **'Delete this recording? It hasn\'t been uploaded anywhere.'**
  String get sync_discard_draft_confirm;

  /// No description provided for @sync_draft.
  ///
  /// In en, this message translates to:
  /// **'Draft'**
  String get sync_draft;

  /// No description provided for @sync_failed.
  ///
  /// In en, this message translates to:
  /// **'Upload failed · Tap to retry'**
  String get sync_failed;

  /// No description provided for @sync_pending.
  ///
  /// In en, this message translates to:
  /// **'Waiting to upload'**
  String get sync_pending;

  /// No description provided for @sync_section_failed_body.
  ///
  /// In en, this message translates to:
  /// **'The upload didn\'t go through. Try again.'**
  String get sync_section_failed_body;

  /// No description provided for @sync_section_pending_online_body.
  ///
  /// In en, this message translates to:
  /// **'Uploads automatically in a moment.'**
  String get sync_section_pending_online_body;

  /// No description provided for @sync_section_uploading_body.
  ///
  /// In en, this message translates to:
  /// **'Sending this trail to your server.'**
  String get sync_section_uploading_body;

  /// No description provided for @sync_section_draft_body.
  ///
  /// In en, this message translates to:
  /// **'This recording is only on this device.'**
  String get sync_section_draft_body;

  /// No description provided for @sync_section_draft_title.
  ///
  /// In en, this message translates to:
  /// **'Not uploaded yet'**
  String get sync_section_draft_title;

  /// No description provided for @sync_section_failed_title.
  ///
  /// In en, this message translates to:
  /// **'Upload failed'**
  String get sync_section_failed_title;

  /// No description provided for @sync_section_pending_offline_body.
  ///
  /// In en, this message translates to:
  /// **'Uploads when you\'re back online'**
  String get sync_section_pending_offline_body;

  /// No description provided for @sync_section_retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get sync_section_retry;

  /// No description provided for @sync_section_upload.
  ///
  /// In en, this message translates to:
  /// **'Upload'**
  String get sync_section_upload;

  /// No description provided for @sync_section_upload_now.
  ///
  /// In en, this message translates to:
  /// **'Upload now'**
  String get sync_section_upload_now;

  /// No description provided for @sync_uploading.
  ///
  /// In en, this message translates to:
  /// **'Uploading…'**
  String get sync_uploading;

  /// No description provided for @tags.
  ///
  /// In en, this message translates to:
  /// **'Tags'**
  String get tags;

  /// No description provided for @theme_dark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get theme_dark;

  /// No description provided for @theme_light.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get theme_light;

  /// No description provided for @theme_system.
  ///
  /// In en, this message translates to:
  /// **'Follow system'**
  String get theme_system;

  /// No description provided for @time_in_motion.
  ///
  /// In en, this message translates to:
  /// **'Time in Motion'**
  String get time_in_motion;

  /// No description provided for @trail.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1 {Trail} other {Trails}}'**
  String trail(num n);

  /// No description provided for @trail_saved_successfully.
  ///
  /// In en, this message translates to:
  /// **'Trail saved successfully'**
  String get trail_saved_successfully;

  /// No description provided for @trail_not_on_this_device.
  ///
  /// In en, this message translates to:
  /// **'This trail is no longer on this device.'**
  String get trail_not_on_this_device;

  /// No description provided for @trail_uploaded_reopen_to_edit.
  ///
  /// In en, this message translates to:
  /// **'This trail finished uploading. Re-open it from your trails to keep editing.'**
  String get trail_uploaded_reopen_to_edit;

  /// No description provided for @some_waypoints_failed_to_save.
  ///
  /// In en, this message translates to:
  /// **'Trail saved, but some waypoints failed to save'**
  String get some_waypoints_failed_to_save;

  /// No description provided for @units.
  ///
  /// In en, this message translates to:
  /// **'Units'**
  String get units;

  /// Item in the three-dot menu of a trail (below 'Edit') and of the user's own summit log cards. Replaces the track's stored elevation gain and loss with values computed from terrain data.
  ///
  /// In en, this message translates to:
  /// **'Update elevation with terrain data'**
  String get update_elevation_with_terrain_data;

  /// No description provided for @users.
  ///
  /// In en, this message translates to:
  /// **'Users'**
  String get users;

  /// No description provided for @username.
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get username;

  /// No description provided for @username_not_unique.
  ///
  /// In en, this message translates to:
  /// **'This username is already taken. Please try another.'**
  String get username_not_unique;

  /// No description provided for @visibilty_status.
  ///
  /// In en, this message translates to:
  /// **'Visibility status'**
  String get visibilty_status;

  /// Noun naming a notification delivery channel: notifications listed in the app and on the web, as opposed to those sent by email. Appears as a toggle label under each notification type.
  ///
  /// In en, this message translates to:
  /// **'App and web'**
  String get web;

  /// No description provided for @waypoints.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1 {Waypoint} other {Waypoints}}'**
  String waypoints(num n);

  /// Sentence fragment on the welcome screen, followed by the untranslated product name: 'Welcome to wanderer'. Keep it as a fragment; the brand name is appended in code and must not be included in the translation.
  ///
  /// In en, this message translates to:
  /// **'Welcome to'**
  String get welcome_to;

  /// No description provided for @wrong_username_or_password.
  ///
  /// In en, this message translates to:
  /// **'Wrong username or password'**
  String get wrong_username_or_password;

  /// No description provided for @oauth_provider_unavailable.
  ///
  /// In en, this message translates to:
  /// **'This server no longer offers this sign-in option.'**
  String get oauth_provider_unavailable;

  /// No description provided for @oauth_login_rate_limited.
  ///
  /// In en, this message translates to:
  /// **'Too many sign-in attempts from your network. Try again in a minute.'**
  String get oauth_login_rate_limited;

  /// No description provided for @oauth_login_rate_limited_seconds.
  ///
  /// In en, this message translates to:
  /// **'Too many sign-in attempts from your network. Try again in {seconds, plural, =1{1 second} other{{seconds} seconds}}.'**
  String oauth_login_rate_limited_seconds(int seconds);

  /// No description provided for @oauth_login_server_unavailable.
  ///
  /// In en, this message translates to:
  /// **'The server is temporarily unavailable. Try signing in again later.'**
  String get oauth_login_server_unavailable;

  /// No description provided for @oauth_login_rejected.
  ///
  /// In en, this message translates to:
  /// **'The server could not start this sign-in. Try again, and update the app if it keeps failing.'**
  String get oauth_login_rejected;

  /// No description provided for @server_incompatible_title.
  ///
  /// In en, this message translates to:
  /// **'Server not supported'**
  String get server_incompatible_title;

  /// No description provided for @server_incompatible.
  ///
  /// In en, this message translates to:
  /// **'This server runs a version of wanderer that the app does not support. Signing in becomes possible once it is updated.'**
  String get server_incompatible;

  /// No description provided for @server_incompatible_version.
  ///
  /// In en, this message translates to:
  /// **'Server version: {version}'**
  String server_incompatible_version(String version);

  /// No description provided for @server_incompatible_docs.
  ///
  /// In en, this message translates to:
  /// **'How to update the server'**
  String get server_incompatible_docs;

  /// No description provided for @you_have_arrived.
  ///
  /// In en, this message translates to:
  /// **'You\'ve arrived'**
  String get you_have_arrived;

  /// No description provided for @settings_categories_confirm_disable_title.
  ///
  /// In en, this message translates to:
  /// **'Hide this category?'**
  String get settings_categories_confirm_disable_title;

  /// No description provided for @settings_categories_confirm_disable_subcategory_title.
  ///
  /// In en, this message translates to:
  /// **'Hide this subcategory?'**
  String get settings_categories_confirm_disable_subcategory_title;

  /// No description provided for @settings_categories_confirm_disable_body.
  ///
  /// In en, this message translates to:
  /// **'{count} of your trails use this category. They will stay published but this filter will be hidden.'**
  String settings_categories_confirm_disable_body(int count);

  /// No description provided for @settings_categories_confirm_view_trails.
  ///
  /// In en, this message translates to:
  /// **'View trails'**
  String get settings_categories_confirm_view_trails;

  /// No description provided for @settings_categories_confirm_disable_confirm.
  ///
  /// In en, this message translates to:
  /// **'Disable anyway'**
  String get settings_categories_confirm_disable_confirm;

  /// No description provided for @settings_categories_empty_title.
  ///
  /// In en, this message translates to:
  /// **'No subcategories'**
  String get settings_categories_empty_title;

  /// No description provided for @settings_categories_empty_body.
  ///
  /// In en, this message translates to:
  /// **'This category has no subcategories to configure.'**
  String get settings_categories_empty_body;

  /// No description provided for @settings_categories_reorder_hint.
  ///
  /// In en, this message translates to:
  /// **'Categories control which trail types you see and in what order. Turn one off to hide it as a filter — your trails stay published, they just won\'t appear under that category. Tap a category to manage its subcategories individually.\n\nTo change the order, press and hold a row, then drag it to a new position. The order you set here is reflected everywhere categories are shown.'**
  String get settings_categories_reorder_hint;

  /// No description provided for @something_went_wrong.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong'**
  String get something_went_wrong;

  /// No description provided for @technical_details.
  ///
  /// In en, this message translates to:
  /// **'Technical Details'**
  String get technical_details;

  /// No description provided for @link.
  ///
  /// In en, this message translates to:
  /// **'Link'**
  String get link;

  /// No description provided for @url.
  ///
  /// In en, this message translates to:
  /// **'URL'**
  String get url;

  /// No description provided for @open_in_new_tab.
  ///
  /// In en, this message translates to:
  /// **'Open in new tab'**
  String get open_in_new_tab;

  /// No description provided for @remove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get remove;

  /// No description provided for @remove_download_confirm_body.
  ///
  /// In en, this message translates to:
  /// **'This removes the downloaded copy from this device. The trail itself is not deleted — you\'ll need to download it again to use it offline.'**
  String get remove_download_confirm_body;

  /// Verb. Confirm button in the rich text editor's link dialog — applies the entered link to the selected text.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get apply;

  /// No description provided for @add_at_least_2_anchors_hint.
  ///
  /// In en, this message translates to:
  /// **'Add at least 2 anchors to see the elevation profile.'**
  String get add_at_least_2_anchors_hint;

  /// No description provided for @reverse_direction.
  ///
  /// In en, this message translates to:
  /// **'Reverse direction'**
  String get reverse_direction;

  /// No description provided for @delete_all.
  ///
  /// In en, this message translates to:
  /// **'Delete all'**
  String get delete_all;

  /// No description provided for @auto_routing.
  ///
  /// In en, this message translates to:
  /// **'Auto-routing'**
  String get auto_routing;

  /// No description provided for @auto_routing_hint.
  ///
  /// In en, this message translates to:
  /// **'Automatically follow roads and paths between anchors.'**
  String get auto_routing_hint;

  /// No description provided for @travel_profile.
  ///
  /// In en, this message translates to:
  /// **'Travel profile'**
  String get travel_profile;

  /// Shown in place of the elevation chart when a trail has too few points with elevation. The track itself may still exist.
  ///
  /// In en, this message translates to:
  /// **'No elevation data'**
  String get no_elevation_data;

  /// No description provided for @available_offline.
  ///
  /// In en, this message translates to:
  /// **'Available offline'**
  String get available_offline;

  /// No description provided for @no_lists_found.
  ///
  /// In en, this message translates to:
  /// **'No lists found'**
  String get no_lists_found;

  /// No description provided for @search_lists.
  ///
  /// In en, this message translates to:
  /// **'Search lists…'**
  String get search_lists;

  /// No description provided for @search_for_a_location.
  ///
  /// In en, this message translates to:
  /// **'Search for a location'**
  String get search_for_a_location;

  /// No description provided for @no_results_for_query.
  ///
  /// In en, this message translates to:
  /// **'No results for \"{query}\"'**
  String no_results_for_query(String query);

  /// Button label that opens the filter options for a trail collection. Verb or noun, whichever reads better as a short button.
  ///
  /// In en, this message translates to:
  /// **'Filter'**
  String get filter;

  /// No description provided for @no_bio_yet.
  ///
  /// In en, this message translates to:
  /// **'No bio yet.'**
  String get no_bio_yet;

  /// Button label that expands a truncated profile bio to its full text
  ///
  /// In en, this message translates to:
  /// **'Show more'**
  String get show_more;

  /// Button label that collapses an expanded profile bio back to its truncated form
  ///
  /// In en, this message translates to:
  /// **'Show less'**
  String get show_less;

  /// Heading above the days and posts on a profile.
  ///
  /// In en, this message translates to:
  /// **'Timeline'**
  String get timeline;

  /// Heading above the timeline posts of the current day.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get today;

  /// Heading above the timeline posts of the day before.
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get yesterday;

  /// Follows a username in the timeline, as in: alice shared a trail.
  ///
  /// In en, this message translates to:
  /// **'shared a trail'**
  String get timeline_shared_trail;

  /// Follows a username in the timeline, as in: alice created a list.
  ///
  /// In en, this message translates to:
  /// **'created a list'**
  String get timeline_created_list;

  /// Follows a username in the timeline, as in: alice logged a summit.
  ///
  /// In en, this message translates to:
  /// **'logged a summit'**
  String get timeline_logged_summit;

  /// Below the first trails of a list in the timeline: how many more it holds.
  ///
  /// In en, this message translates to:
  /// **'{count} more'**
  String timeline_list_more(int count);

  /// At the end of the timeline, once every post has loaded.
  ///
  /// In en, this message translates to:
  /// **'You\'re all caught up.'**
  String get timeline_end;

  /// At the end of the timeline when the next posts failed to load. A Try again button follows it.
  ///
  /// In en, this message translates to:
  /// **'More posts could not be loaded.'**
  String get timeline_load_more_failed;

  /// Heading above the bio on a profile.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get profile_about;

  /// Shown under the Timeline heading on your own profile when it has no activity yet. A New Trail button follows it.
  ///
  /// In en, this message translates to:
  /// **'You have no activity yet.'**
  String get profile_feed_empty_own;

  /// Shown under the Timeline heading on another user profile when it has no activity yet.
  ///
  /// In en, this message translates to:
  /// **'{username} has no activity yet.'**
  String profile_feed_empty_other(String username);

  /// No description provided for @find_people.
  ///
  /// In en, this message translates to:
  /// **'Find people'**
  String get find_people;

  /// No description provided for @profile_trails_empty_other_title.
  ///
  /// In en, this message translates to:
  /// **'No public trails yet'**
  String get profile_trails_empty_other_title;

  /// No description provided for @profile_trails_empty_other_body.
  ///
  /// In en, this message translates to:
  /// **'Trails {username} makes public will appear here.'**
  String profile_trails_empty_other_body(String username);

  /// No description provided for @profile_lists_empty_own_title.
  ///
  /// In en, this message translates to:
  /// **'No lists yet'**
  String get profile_lists_empty_own_title;

  /// No description provided for @profile_lists_empty_own_body.
  ///
  /// In en, this message translates to:
  /// **'Lists group trails into collections, like a multi-day trek or your local favorites. Tap the plus button to create one.'**
  String get profile_lists_empty_own_body;

  /// No description provided for @profile_lists_empty_other_title.
  ///
  /// In en, this message translates to:
  /// **'No public lists yet'**
  String get profile_lists_empty_other_title;

  /// No description provided for @profile_lists_empty_other_body.
  ///
  /// In en, this message translates to:
  /// **'Lists {username} makes public will appear here.'**
  String profile_lists_empty_other_body(String username);

  /// No description provided for @profile_following_empty_title.
  ///
  /// In en, this message translates to:
  /// **'Not following anyone yet'**
  String get profile_following_empty_title;

  /// No description provided for @profile_following_empty_own_body.
  ///
  /// In en, this message translates to:
  /// **'Follow people to stay up to date with their newest public trails, including people on other instances.'**
  String get profile_following_empty_own_body;

  /// No description provided for @profile_following_empty_other_body.
  ///
  /// In en, this message translates to:
  /// **'Accounts {username} follows will appear here.'**
  String profile_following_empty_other_body(String username);

  /// No description provided for @profile_followers_empty_title.
  ///
  /// In en, this message translates to:
  /// **'No followers yet'**
  String get profile_followers_empty_title;

  /// No description provided for @profile_followers_empty_own_body.
  ///
  /// In en, this message translates to:
  /// **'People who follow you will appear here and stay up to date with your newest public trails.'**
  String get profile_followers_empty_own_body;

  /// No description provided for @profile_followers_empty_other_body.
  ///
  /// In en, this message translates to:
  /// **'People who follow {username} will appear here.'**
  String profile_followers_empty_other_body(String username);

  /// No description provided for @library_empty_title.
  ///
  /// In en, this message translates to:
  /// **'No downloaded trails'**
  String get library_empty_title;

  /// No description provided for @library_empty_body.
  ///
  /// In en, this message translates to:
  /// **'Trails you download are kept here so you can open them offline.'**
  String get library_empty_body;

  /// No description provided for @library_empty_search_body.
  ///
  /// In en, this message translates to:
  /// **'Try a different search term or clear your filters.'**
  String get library_empty_search_body;

  /// No description provided for @search_location.
  ///
  /// In en, this message translates to:
  /// **'Search location'**
  String get search_location;

  /// No description provided for @no_servers_match_query.
  ///
  /// In en, this message translates to:
  /// **'No servers match \"{query}\"'**
  String no_servers_match_query(String query);

  /// No description provided for @use_custom_url_instead.
  ///
  /// In en, this message translates to:
  /// **'Use custom URL instead'**
  String get use_custom_url_instead;

  /// Item in the three-dot menu of a trail (below 'Edit') and of the user's own summit log cards, shown once the elevation was replaced with terrain data. Resets the elevation gain and loss to the values computed from the heights recorded in the track file.
  ///
  /// In en, this message translates to:
  /// **'Reset elevation data'**
  String get reset_elevation_data;

  /// No description provided for @select_instance.
  ///
  /// In en, this message translates to:
  /// **'Select Instance'**
  String get select_instance;

  /// No description provided for @enter_server_url_hint.
  ///
  /// In en, this message translates to:
  /// **'Enter server URL (e.g. wanderer.to)'**
  String get enter_server_url_hint;

  /// No description provided for @last_used.
  ///
  /// In en, this message translates to:
  /// **'Last used'**
  String get last_used;

  /// No description provided for @community_instances.
  ///
  /// In en, this message translates to:
  /// **'Community instances'**
  String get community_instances;

  /// No description provided for @search_library.
  ///
  /// In en, this message translates to:
  /// **'Search library…'**
  String get search_library;

  /// No description provided for @language_and_units.
  ///
  /// In en, this message translates to:
  /// **'{language} & {units}'**
  String language_and_units(String language, String units);

  /// No description provided for @edit_route.
  ///
  /// In en, this message translates to:
  /// **'Edit route'**
  String get edit_route;

  /// No description provided for @undo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get undo;

  /// No description provided for @redo.
  ///
  /// In en, this message translates to:
  /// **'Redo'**
  String get redo;

  /// No description provided for @bold.
  ///
  /// In en, this message translates to:
  /// **'Bold'**
  String get bold;

  /// No description provided for @italic.
  ///
  /// In en, this message translates to:
  /// **'Italic'**
  String get italic;

  /// No description provided for @underline.
  ///
  /// In en, this message translates to:
  /// **'Underline'**
  String get underline;

  /// No description provided for @bullet_list.
  ///
  /// In en, this message translates to:
  /// **'Bullet list'**
  String get bullet_list;

  /// No description provided for @mention_someone.
  ///
  /// In en, this message translates to:
  /// **'Mention someone'**
  String get mention_someone;

  /// No description provided for @ordered_list.
  ///
  /// In en, this message translates to:
  /// **'Ordered list'**
  String get ordered_list;

  /// No description provided for @blockquote.
  ///
  /// In en, this message translates to:
  /// **'Blockquote'**
  String get blockquote;

  /// No description provided for @library.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get library;

  /// No description provided for @settings_offline_regions_title.
  ///
  /// In en, this message translates to:
  /// **'Offline Maps/Regions'**
  String get settings_offline_regions_title;

  /// No description provided for @regions_search_hint.
  ///
  /// In en, this message translates to:
  /// **'Search regions'**
  String get regions_search_hint;

  /// No description provided for @regions_dem_toggle_label.
  ///
  /// In en, this message translates to:
  /// **'Download elevation data (DEM)'**
  String get regions_dem_toggle_label;

  /// No description provided for @regions_dem_toggle_caption.
  ///
  /// In en, this message translates to:
  /// **'Adds hillshading; increases download size'**
  String get regions_dem_toggle_caption;

  /// No description provided for @regions_update_available.
  ///
  /// In en, this message translates to:
  /// **'Update available'**
  String get regions_update_available;

  /// No description provided for @regions_update_action.
  ///
  /// In en, this message translates to:
  /// **'Update'**
  String get regions_update_action;

  /// No description provided for @regions_retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get regions_retry;

  /// No description provided for @regions_not_yet_available.
  ///
  /// In en, this message translates to:
  /// **'Not yet available'**
  String get regions_not_yet_available;

  /// No description provided for @regions_build_failed.
  ///
  /// In en, this message translates to:
  /// **'Build failed'**
  String get regions_build_failed;

  /// No description provided for @regions_delete_confirm_title.
  ///
  /// In en, this message translates to:
  /// **'Delete {name}?'**
  String regions_delete_confirm_title(String name);

  /// No description provided for @regions_delete_confirm_body.
  ///
  /// In en, this message translates to:
  /// **'This removes the downloaded map and elevation data for this region. You\'ll need to download it again to use it offline.'**
  String get regions_delete_confirm_body;

  /// No description provided for @regions_delete_confirm_action.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get regions_delete_confirm_action;

  /// No description provided for @regions_disk_usage_summary.
  ///
  /// In en, this message translates to:
  /// **'{size} used across {count} downloaded region(s)'**
  String regions_disk_usage_summary(String size, num count);

  /// No description provided for @regions_empty_search_title.
  ///
  /// In en, this message translates to:
  /// **'No matching regions'**
  String get regions_empty_search_title;

  /// No description provided for @regions_empty_search_body.
  ///
  /// In en, this message translates to:
  /// **'Try a different search term.'**
  String get regions_empty_search_body;

  /// No description provided for @regions_empty_catalog_title.
  ///
  /// In en, this message translates to:
  /// **'No offline regions available'**
  String get regions_empty_catalog_title;

  /// No description provided for @regions_empty_catalog_body.
  ///
  /// In en, this message translates to:
  /// **'Ask your Wanderer instance administrator to configure downloadable regions.'**
  String get regions_empty_catalog_body;

  /// No description provided for @regions_vector_tile_title.
  ///
  /// In en, this message translates to:
  /// **'Vector'**
  String get regions_vector_tile_title;

  /// No description provided for @regions_dem_tile_title.
  ///
  /// In en, this message translates to:
  /// **'Elevation data'**
  String get regions_dem_tile_title;

  /// No description provided for @regions_download_failed.
  ///
  /// In en, this message translates to:
  /// **'Download failed'**
  String get regions_download_failed;

  /// No description provided for @regions_dem_locked_subtitle.
  ///
  /// In en, this message translates to:
  /// **'Download map data first'**
  String get regions_dem_locked_subtitle;

  /// No description provided for @regions_offline_unavailable_title.
  ///
  /// In en, this message translates to:
  /// **'Can\'t load regions'**
  String get regions_offline_unavailable_title;

  /// No description provided for @regions_offline_unavailable_body.
  ///
  /// In en, this message translates to:
  /// **'Connect to the internet to browse and manage downloadable regions.'**
  String get regions_offline_unavailable_body;

  /// No description provided for @regions_map_geometry_failed.
  ///
  /// In en, this message translates to:
  /// **'Could not load region outline'**
  String get regions_map_geometry_failed;

  /// No description provided for @regions_map_back_label.
  ///
  /// In en, this message translates to:
  /// **'Back to regions'**
  String get regions_map_back_label;

  /// No description provided for @regions_group_expand_label.
  ///
  /// In en, this message translates to:
  /// **'Expand {name}'**
  String regions_group_expand_label(String name);

  /// No description provided for @regions_group_collapse_label.
  ///
  /// In en, this message translates to:
  /// **'Collapse {name}'**
  String regions_group_collapse_label(String name);

  /// Title shown by the shared offline takeover state (map, list, profile) when the backend is unreachable.
  ///
  /// In en, this message translates to:
  /// **'You\'re offline'**
  String get offline_title;

  /// Retry button label on the shared offline takeover state.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get offline_try_again;

  /// Body copy for the map screen's offline takeover.
  ///
  /// In en, this message translates to:
  /// **'Connect to the internet to load the map. Downloaded trails are still available.'**
  String get offline_map_body;

  /// Body copy for the list screen's offline takeover.
  ///
  /// In en, this message translates to:
  /// **'Connect to the internet to load lists.'**
  String get offline_list_body;

  /// Body copy for the profile screen's offline takeover of network-only sections.
  ///
  /// In en, this message translates to:
  /// **'Connect to the internet to load your full profile.'**
  String get offline_profile_body;

  /// No description provided for @offline_settings_banner.
  ///
  /// In en, this message translates to:
  /// **'You\'re offline. Settings are read-only until you reconnect.'**
  String get offline_settings_banner;

  /// No description provided for @offline_action_unavailable.
  ///
  /// In en, this message translates to:
  /// **'You\'re offline — try again once you\'re back online.'**
  String get offline_action_unavailable;

  /// Body copy for the categories and subcategories settings screens' offline state.
  ///
  /// In en, this message translates to:
  /// **'Connect to the internet to manage categories.'**
  String get offline_categories_body;

  /// Body copy shown inside the map screen's draggable trail-results sheet when offline.
  ///
  /// In en, this message translates to:
  /// **'Connect to the internet to search for trails. Downloaded trails are still available.'**
  String get offline_trail_search_body;

  /// Heading of the map screen panel shown after tapping an empty spot on the map.
  ///
  /// In en, this message translates to:
  /// **'Selected location'**
  String get selected_location;

  /// Body of the map screen's selected-location panel. distance is pre-formatted with its unit, e.g. '2.40 km' or '350 m'.
  ///
  /// In en, this message translates to:
  /// **'{distance} from your location'**
  String distance_from_your_location(String distance);

  /// Button in the map screen's selected-location panel that opens the route planner centered on that location.
  ///
  /// In en, this message translates to:
  /// **'Plan route from here'**
  String get plan_route_from_here;

  /// Heading above the search history shown on the search screens while the query is empty.
  ///
  /// In en, this message translates to:
  /// **'Recent searches'**
  String get recent_searches;

  /// Tooltip of the trashcan next to the search history heading, and title of its confirmation dialog.
  ///
  /// In en, this message translates to:
  /// **'Clear search history'**
  String get clear_search_history;

  /// Body of the dialog confirming that the whole search history is removed.
  ///
  /// In en, this message translates to:
  /// **'Remove all recent searches?'**
  String get clear_search_history_confirm;

  /// Noun. Shown in the navigation banner after the last turn, when the next point is the end of the route. A countdown such as 'in 400 m' is shown below it.
  ///
  /// In en, this message translates to:
  /// **'Destination'**
  String get destination;

  /// Label of an on/off button on the navigation map that shows or hides the planned trail with its markers, not the track being recorded.
  ///
  /// In en, this message translates to:
  /// **'Show track'**
  String get show_track;

  /// Label of the field on a trail's comments tab that opens the comment editor, and title of that editor.
  ///
  /// In en, this message translates to:
  /// **'Add a comment'**
  String get add_comment;

  /// No description provided for @edit_comment.
  ///
  /// In en, this message translates to:
  /// **'Edit comment'**
  String get edit_comment;

  /// Verb. Button that publishes a new comment.
  ///
  /// In en, this message translates to:
  /// **'Post'**
  String get post_comment;

  /// No description provided for @delete_comment_confirm.
  ///
  /// In en, this message translates to:
  /// **'Delete this comment? This can\'t be undone.'**
  String get delete_comment_confirm;

  /// Asked when leaving the comment editor with text that was not posted or saved. Answered with 'Discard' or 'Cancel'.
  ///
  /// In en, this message translates to:
  /// **'Discard your comment?'**
  String get discard_comment_confirm;

  /// No description provided for @error_saving_comment.
  ///
  /// In en, this message translates to:
  /// **'Your comment could not be saved. Try again.'**
  String get error_saving_comment;

  /// No description provided for @error_deleting_comment.
  ///
  /// In en, this message translates to:
  /// **'Error deleting comment'**
  String get error_deleting_comment;

  /// Hint shown inside the empty text editor for a trail comment.
  ///
  /// In en, this message translates to:
  /// **'Write a comment…'**
  String get comment_placeholder;

  /// Title of the screen behind the plus button, with a section each for a new trail and a new list.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get create;

  /// No description provided for @new_list.
  ///
  /// In en, this message translates to:
  /// **'New List'**
  String get new_list;

  /// No description provided for @edit_list.
  ///
  /// In en, this message translates to:
  /// **'Edit List'**
  String get edit_list;

  /// No description provided for @create_list.
  ///
  /// In en, this message translates to:
  /// **'Create list'**
  String get create_list;

  /// No description provided for @create_list_description.
  ///
  /// In en, this message translates to:
  /// **'Group trails into a collection, like a multi-day trek or your local favorites.'**
  String get create_list_description;

  /// No description provided for @list_image_add.
  ///
  /// In en, this message translates to:
  /// **'Add image'**
  String get list_image_add;

  /// No description provided for @list_image_change.
  ///
  /// In en, this message translates to:
  /// **'Change image'**
  String get list_image_change;

  /// No description provided for @list_image_remove.
  ///
  /// In en, this message translates to:
  /// **'Remove image'**
  String get list_image_remove;

  /// No description provided for @list_image_too_large.
  ///
  /// In en, this message translates to:
  /// **'This image is too large. Choose one below 5 MB.'**
  String get list_image_too_large;

  /// No description provided for @list_add_trails.
  ///
  /// In en, this message translates to:
  /// **'Add trails'**
  String get list_add_trails;

  /// No description provided for @list_reorder_trails_hint.
  ///
  /// In en, this message translates to:
  /// **'Long-press and drag to reorder trails.'**
  String get list_reorder_trails_hint;

  /// No description provided for @manage_lists.
  ///
  /// In en, this message translates to:
  /// **'Manage lists'**
  String get manage_lists;

  /// No description provided for @no_own_lists.
  ///
  /// In en, this message translates to:
  /// **'You have no lists yet'**
  String get no_own_lists;

  /// No description provided for @list_no_trails.
  ///
  /// In en, this message translates to:
  /// **'This list has no trails yet.'**
  String get list_no_trails;

  /// Below the trails in the list editor, when others added private trails that are not shared with the user.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {This list also holds 1 trail you can\'t see. It stays in the list.} other {This list also holds {count} trails you can\'t see. They stay in the list.}}'**
  String list_hidden_trails(int count);

  /// No description provided for @search_trails.
  ///
  /// In en, this message translates to:
  /// **'Search trails…'**
  String get search_trails;

  /// Heading above the trails offered for a list before the user types a search.
  ///
  /// In en, this message translates to:
  /// **'Your trails'**
  String get your_trails;

  /// No description provided for @public_federation_hint.
  ///
  /// In en, this message translates to:
  /// **'Public content is also sent to your followers on other servers. Setting it back to private does not remove those copies. Only deleting it does.'**
  String get public_federation_hint;

  /// No description provided for @private_federation_hint.
  ///
  /// In en, this message translates to:
  /// **'Copies already sent to other servers stay there. Only deleting removes them.'**
  String get private_federation_hint;

  /// Asked when saving a public list. Answered with 'Cancel', 'Keep private' or 'Make public'.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {This list is public, but 1 of your trails in it is private. Others won\'t see that trail unless you make it public too.} other {This list is public, but {count} of your trails in it are private. Others won\'t see those trails unless you make them public too.}}'**
  String list_private_trails_confirm(int count);

  /// No description provided for @keep_private.
  ///
  /// In en, this message translates to:
  /// **'Keep private'**
  String get keep_private;

  /// No description provided for @make_public.
  ///
  /// In en, this message translates to:
  /// **'Make public'**
  String get make_public;

  /// No description provided for @list_saved_successfully.
  ///
  /// In en, this message translates to:
  /// **'List saved successfully'**
  String get list_saved_successfully;

  /// No description provided for @error_saving_list.
  ///
  /// In en, this message translates to:
  /// **'Error saving list'**
  String get error_saving_list;

  /// No description provided for @error_loading_list.
  ///
  /// In en, this message translates to:
  /// **'The list could not be loaded.'**
  String get error_loading_list;

  /// No description provided for @error_deleting_list.
  ///
  /// In en, this message translates to:
  /// **'Error deleting list'**
  String get error_deleting_list;

  /// No description provided for @delete_list_confirm.
  ///
  /// In en, this message translates to:
  /// **'Do you really want to delete this list? The trails in the list will still be available.'**
  String get delete_list_confirm;

  /// No description provided for @discard_list_confirm.
  ///
  /// In en, this message translates to:
  /// **'Discard your changes to this list?'**
  String get discard_list_confirm;

  /// No description provided for @no_notifications.
  ///
  /// In en, this message translates to:
  /// **'No notifications'**
  String get no_notifications;

  /// No description provided for @mark_all_as_read.
  ///
  /// In en, this message translates to:
  /// **'Mark all as read'**
  String get mark_all_as_read;

  /// No description provided for @notification_unread.
  ///
  /// In en, this message translates to:
  /// **'Unread'**
  String get notification_unread;

  /// No description provided for @error_marking_notifications.
  ///
  /// In en, this message translates to:
  /// **'Not all notifications could be marked as read.'**
  String get error_marking_notifications;

  /// No description provided for @offline_notifications_body.
  ///
  /// In en, this message translates to:
  /// **'Your notifications will show up here once you are back online.'**
  String get offline_notifications_body;

  /// No description provided for @notification_trail_share.
  ///
  /// In en, this message translates to:
  /// **'{user} shared a trail with you'**
  String notification_trail_share(String user);

  /// No description provided for @notification_list_share.
  ///
  /// In en, this message translates to:
  /// **'{user} shared a list with you'**
  String notification_list_share(String user);

  /// No description provided for @notification_new_follower.
  ///
  /// In en, this message translates to:
  /// **'You have a new follower'**
  String get notification_new_follower;

  /// No description provided for @notification_trail_comment.
  ///
  /// In en, this message translates to:
  /// **'{user} left a comment on your trail \"{trail}\"'**
  String notification_trail_comment(String user, String trail);

  /// No description provided for @notification_trail_like.
  ///
  /// In en, this message translates to:
  /// **'{user} liked your trail \"{trail}\"'**
  String notification_trail_like(String user, String trail);

  /// No description provided for @notification_summit_log_create.
  ///
  /// In en, this message translates to:
  /// **'{user} created a summit log on your trail \"{trail}\"'**
  String notification_summit_log_create(String user, String trail);

  /// No description provided for @notification_comment_mention.
  ///
  /// In en, this message translates to:
  /// **'{user} mentioned you in a comment'**
  String notification_comment_mention(String user);

  /// No description provided for @notification_trail_mention.
  ///
  /// In en, this message translates to:
  /// **'{user} mentioned you in a trail'**
  String notification_trail_mention(String user);

  /// No description provided for @notification_summit_log_mention.
  ///
  /// In en, this message translates to:
  /// **'{user} mentioned you in a summit log'**
  String notification_summit_log_mention(String user);

  /// No description provided for @notification_unknown.
  ///
  /// In en, this message translates to:
  /// **'New notification from {user}'**
  String notification_unknown(String user);

  /// No description provided for @share_trail.
  ///
  /// In en, this message translates to:
  /// **'Share trail'**
  String get share_trail;

  /// No description provided for @share_list.
  ///
  /// In en, this message translates to:
  /// **'Share list'**
  String get share_list;

  /// No description provided for @share_search_hint.
  ///
  /// In en, this message translates to:
  /// **'Name or @user@server'**
  String get share_search_hint;

  /// No description provided for @share_nobody_found.
  ///
  /// In en, this message translates to:
  /// **'Nobody else found'**
  String get share_nobody_found;

  /// No description provided for @shared_with.
  ///
  /// In en, this message translates to:
  /// **'Shared with'**
  String get shared_with;

  /// No description provided for @not_shared.
  ///
  /// In en, this message translates to:
  /// **'Not shared with anyone'**
  String get not_shared;

  /// No description provided for @can_view.
  ///
  /// In en, this message translates to:
  /// **'Can view'**
  String get can_view;

  /// No description provided for @can_edit.
  ///
  /// In en, this message translates to:
  /// **'Can edit'**
  String get can_edit;

  /// No description provided for @share_remote_view_only.
  ///
  /// In en, this message translates to:
  /// **'People on other servers can only view.'**
  String get share_remote_view_only;

  /// No description provided for @share_trail_must_be_public.
  ///
  /// In en, this message translates to:
  /// **'A trail must be public to be shared with people on other servers.'**
  String get share_trail_must_be_public;

  /// No description provided for @share_list_must_be_public.
  ///
  /// In en, this message translates to:
  /// **'A list must be public to be shared with people on other servers.'**
  String get share_list_must_be_public;

  /// No description provided for @share_list_info.
  ///
  /// In en, this message translates to:
  /// **'Sharing a list also shares your private trails in it with people on your server. People on other servers only see public trails.'**
  String get share_list_info;

  /// No description provided for @stop_sharing_confirm.
  ///
  /// In en, this message translates to:
  /// **'Stop sharing with {user}?'**
  String stop_sharing_confirm(String user);

  /// No description provided for @stop_sharing_list_note.
  ///
  /// In en, this message translates to:
  /// **'Trails that were shared along with the list stay shared.'**
  String get stop_sharing_list_note;

  /// No description provided for @public_access.
  ///
  /// In en, this message translates to:
  /// **'Public access'**
  String get public_access;

  /// No description provided for @link_access_limited.
  ///
  /// In en, this message translates to:
  /// **'Limited'**
  String get link_access_limited;

  /// No description provided for @link_access_limited_description.
  ///
  /// In en, this message translates to:
  /// **'Only people with access can open the link'**
  String get link_access_limited_description;

  /// No description provided for @link_access_everyone.
  ///
  /// In en, this message translates to:
  /// **'Everyone with the link'**
  String get link_access_everyone;

  /// No description provided for @link_access_everyone_description.
  ///
  /// In en, this message translates to:
  /// **'Anyone on the internet who has the link can see this trail'**
  String get link_access_everyone_description;

  /// No description provided for @share_public_hint.
  ///
  /// In en, this message translates to:
  /// **'This is public: everyone can open the link.'**
  String get share_public_hint;

  /// No description provided for @share_list_private_hint.
  ///
  /// In en, this message translates to:
  /// **'Only people with access can open the link.'**
  String get share_list_private_hint;

  /// No description provided for @link_copied.
  ///
  /// In en, this message translates to:
  /// **'Link copied'**
  String get link_copied;

  /// No description provided for @error_sharing.
  ///
  /// In en, this message translates to:
  /// **'The change could not be saved.'**
  String get error_sharing;

  /// No description provided for @error_loading_shares.
  ///
  /// In en, this message translates to:
  /// **'Could not load who this is shared with.'**
  String get error_loading_shares;

  /// No description provided for @error_sharing_list_trails.
  ///
  /// In en, this message translates to:
  /// **'The list is shared, but not all of your private trails in it.'**
  String get error_sharing_list_trails;

  /// Asked when adding private trails to a shared list. {names} is one or more names. Answered with 'Don't share' or 'Share'.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {{names} can open this list, but not the private trail you are adding. Share the trail as well?} other {{names} can open this list, but not the {count} private trails you are adding. Share the trails as well?}}'**
  String share_new_trails_confirm(int count, String names);

  /// No description provided for @dont_share.
  ///
  /// In en, this message translates to:
  /// **'Don\'t share'**
  String get dont_share;

  /// No description provided for @error_sharing_trails.
  ///
  /// In en, this message translates to:
  /// **'The list was saved, but the trails could not be shared.'**
  String get error_sharing_trails;

  /// No description provided for @shared_by_view.
  ///
  /// In en, this message translates to:
  /// **'Shared by {user}. You can view it.'**
  String shared_by_view(String user);

  /// No description provided for @shared_by_edit.
  ///
  /// In en, this message translates to:
  /// **'Shared by {user}. You can edit it.'**
  String shared_by_edit(String user);

  /// No description provided for @export.
  ///
  /// In en, this message translates to:
  /// **'Export'**
  String get export;

  /// No description provided for @export_trail.
  ///
  /// In en, this message translates to:
  /// **'Export trail'**
  String get export_trail;

  /// No description provided for @export_format.
  ///
  /// In en, this message translates to:
  /// **'File format'**
  String get export_format;

  /// No description provided for @export_include.
  ///
  /// In en, this message translates to:
  /// **'Include'**
  String get export_include;

  /// No description provided for @export_zip_hint.
  ///
  /// In en, this message translates to:
  /// **'With photos or the summit book you get a ZIP file.'**
  String get export_zip_hint;

  /// No description provided for @needs_connection.
  ///
  /// In en, this message translates to:
  /// **'Needs a connection'**
  String get needs_connection;

  /// No description provided for @export_saved.
  ///
  /// In en, this message translates to:
  /// **'Trail exported'**
  String get export_saved;

  /// No description provided for @error_exporting_trail.
  ///
  /// In en, this message translates to:
  /// **'The trail could not be exported.'**
  String get error_exporting_trail;

  /// No description provided for @select_all.
  ///
  /// In en, this message translates to:
  /// **'Select all'**
  String get select_all;

  /// No description provided for @deselect_all.
  ///
  /// In en, this message translates to:
  /// **'Deselect all'**
  String get deselect_all;

  /// No description provided for @selected_of_total.
  ///
  /// In en, this message translates to:
  /// **'{selected} of {total} selected'**
  String selected_of_total(int selected, int total);

  /// No description provided for @take_photo.
  ///
  /// In en, this message translates to:
  /// **'Take a photo'**
  String get take_photo;

  /// No description provided for @photo_waypoint_failed.
  ///
  /// In en, this message translates to:
  /// **'The photo could not be added.'**
  String get photo_waypoint_failed;

  /// No description provided for @camera_unavailable.
  ///
  /// In en, this message translates to:
  /// **'The camera could not be opened. Check the camera permission in the settings.'**
  String get camera_unavailable;

  /// No description provided for @exit_deletes_photos.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {Exiting without saving deletes the photo you took.} other {Exiting without saving deletes the {count} photos you took.}}'**
  String exit_deletes_photos(int count);

  /// No description provided for @navigation.
  ///
  /// In en, this message translates to:
  /// **'Navigation'**
  String get navigation;

  /// No description provided for @off_route_title.
  ///
  /// In en, this message translates to:
  /// **'You\'ve left the trail'**
  String get off_route_title;

  /// No description provided for @off_route_distance.
  ///
  /// In en, this message translates to:
  /// **'The trail is {distance} away'**
  String off_route_distance(String distance);

  /// No description provided for @off_route_alert.
  ///
  /// In en, this message translates to:
  /// **'Off-route alert'**
  String get off_route_alert;

  /// No description provided for @off_route_alert_description.
  ///
  /// In en, this message translates to:
  /// **'Vibrates and shows a message when you leave the trail while navigating.'**
  String get off_route_alert_description;

  /// No description provided for @arrival_alert.
  ///
  /// In en, this message translates to:
  /// **'Arrival alert'**
  String get arrival_alert;

  /// No description provided for @arrival_alert_description.
  ///
  /// In en, this message translates to:
  /// **'Vibrates and shows a message when you reach the end of the trail while navigating.'**
  String get arrival_alert_description;

  /// Label above the distance left to the end of the trail, on the navigation screen. Keep it short: a third of the screen's width.
  ///
  /// In en, this message translates to:
  /// **'To the end'**
  String get distance_to_end;

  /// This and the other maneuver_ texts are directions shown on the navigation screen and in notifications, on foot and by bike, for example 'Turn right'. Short, without a full stop. English users never see these texts: they get the server's English, which also names the street. Leave a text out rather than copying the English one.
  ///
  /// In en, this message translates to:
  /// **'Follow the trail'**
  String get maneuver_start;

  /// No description provided for @maneuver_straight.
  ///
  /// In en, this message translates to:
  /// **'Continue straight ahead'**
  String get maneuver_straight;

  /// No description provided for @maneuver_slight_right.
  ///
  /// In en, this message translates to:
  /// **'Turn slightly right'**
  String get maneuver_slight_right;

  /// No description provided for @maneuver_right.
  ///
  /// In en, this message translates to:
  /// **'Turn right'**
  String get maneuver_right;

  /// No description provided for @maneuver_sharp_right.
  ///
  /// In en, this message translates to:
  /// **'Turn sharp right'**
  String get maneuver_sharp_right;

  /// No description provided for @maneuver_u_turn.
  ///
  /// In en, this message translates to:
  /// **'Turn around'**
  String get maneuver_u_turn;

  /// No description provided for @maneuver_sharp_left.
  ///
  /// In en, this message translates to:
  /// **'Turn sharp left'**
  String get maneuver_sharp_left;

  /// No description provided for @maneuver_left.
  ///
  /// In en, this message translates to:
  /// **'Turn left'**
  String get maneuver_left;

  /// No description provided for @maneuver_slight_left.
  ///
  /// In en, this message translates to:
  /// **'Turn slightly left'**
  String get maneuver_slight_left;

  /// No description provided for @maneuver_ramp_right.
  ///
  /// In en, this message translates to:
  /// **'Take the ramp on the right'**
  String get maneuver_ramp_right;

  /// No description provided for @maneuver_ramp_left.
  ///
  /// In en, this message translates to:
  /// **'Take the ramp on the left'**
  String get maneuver_ramp_left;

  /// No description provided for @maneuver_exit_right.
  ///
  /// In en, this message translates to:
  /// **'Take the exit on the right'**
  String get maneuver_exit_right;

  /// No description provided for @maneuver_exit_left.
  ///
  /// In en, this message translates to:
  /// **'Take the exit on the left'**
  String get maneuver_exit_left;

  /// No description provided for @maneuver_keep_right.
  ///
  /// In en, this message translates to:
  /// **'Keep right'**
  String get maneuver_keep_right;

  /// No description provided for @maneuver_keep_left.
  ///
  /// In en, this message translates to:
  /// **'Keep left'**
  String get maneuver_keep_left;

  /// No description provided for @maneuver_enter_roundabout.
  ///
  /// In en, this message translates to:
  /// **'Enter the roundabout'**
  String get maneuver_enter_roundabout;

  /// No description provided for @maneuver_exit_roundabout.
  ///
  /// In en, this message translates to:
  /// **'Leave the roundabout'**
  String get maneuver_exit_roundabout;

  /// No description provided for @maneuver_ferry.
  ///
  /// In en, this message translates to:
  /// **'Take the ferry'**
  String get maneuver_ferry;

  /// No description provided for @maneuver_leave_ferry.
  ///
  /// In en, this message translates to:
  /// **'Leave the ferry'**
  String get maneuver_leave_ferry;

  /// No description provided for @maneuver_merge_right.
  ///
  /// In en, this message translates to:
  /// **'Merge right'**
  String get maneuver_merge_right;

  /// No description provided for @maneuver_merge_left.
  ///
  /// In en, this message translates to:
  /// **'Merge left'**
  String get maneuver_merge_left;

  /// No description provided for @turn_cues.
  ///
  /// In en, this message translates to:
  /// **'Turn cues'**
  String get turn_cues;

  /// No description provided for @turn_cues_description.
  ///
  /// In en, this message translates to:
  /// **'Vibrates and shows a message shortly before a turn while navigating.'**
  String get turn_cues_description;

  /// Second line of a turn notification, for the turn that follows: 'Then, after 45 m: Turn left.'
  ///
  /// In en, this message translates to:
  /// **'Then, after {distance}: {instruction}'**
  String turn_cue_then(String distance, String instruction);
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>[
    'ca',
    'cs',
    'de',
    'en',
    'es',
    'eu',
    'fr',
    'hu',
    'it',
    'nl',
    'no',
    'pl',
    'pt',
    'ru',
    'zh',
  ].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'ca':
      return AppLocalizationsCa();
    case 'cs':
      return AppLocalizationsCs();
    case 'de':
      return AppLocalizationsDe();
    case 'en':
      return AppLocalizationsEn();
    case 'es':
      return AppLocalizationsEs();
    case 'eu':
      return AppLocalizationsEu();
    case 'fr':
      return AppLocalizationsFr();
    case 'hu':
      return AppLocalizationsHu();
    case 'it':
      return AppLocalizationsIt();
    case 'nl':
      return AppLocalizationsNl();
    case 'no':
      return AppLocalizationsNo();
    case 'pl':
      return AppLocalizationsPl();
    case 'pt':
      return AppLocalizationsPt();
    case 'ru':
      return AppLocalizationsRu();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
