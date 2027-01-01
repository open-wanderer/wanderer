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

  /// Settings: entry and title of the screen where the light or dark theme is chosen.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get appearance;

  /// Title of the account settings screen (email, password, bio, delete account).
  ///
  /// In en, this message translates to:
  /// **'Account'**
  String get account;

  /// Text of the dialog that asks for confirmation before the user's own account is deleted.
  ///
  /// In en, this message translates to:
  /// **'You are about to delete your account. All your trails will also be deleted. Do you want to proceed?'**
  String get account_delete_confirm;

  /// Privacy settings: heading above the choice between a public and a private account.
  ///
  /// In en, this message translates to:
  /// **'Account privacy'**
  String get account_privacy;

  /// Button on the user's own profile without a bio, and label of the bio field in the account settings. 'Bio' is a short text about oneself.
  ///
  /// In en, this message translates to:
  /// **'Add Bio'**
  String get add_bio;

  /// Short message after the user saved their bio (the short text about themselves).
  ///
  /// In en, this message translates to:
  /// **'Bio saved successfully'**
  String get bio_saved_successfully;

  /// Title of the form for a new waypoint, a marked point along a trail.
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

  /// Label above the average speed while navigating or recording. Little space: keep it short, an abbreviation is fine.
  ///
  /// In en, this message translates to:
  /// **'Avg. Speed'**
  String get average_speed;

  /// Text of the dialog that explains why the app needs the location in the background, shown on Android before the system settings open. Google Play requires this explanation, so keep the full meaning.
  ///
  /// In en, this message translates to:
  /// **'wanderer collects location data in the background so your trail keeps recording when the screen is off or the app is closed. Your recorded track stays on your device until you choose to save the trail.\n\nAndroid only offers this in system settings: open Permissions → Location and choose \"Allow all the time\".'**
  String get background_location_body;

  /// Button in the dialog about background location. Goes on to the system's permission settings.
  ///
  /// In en, this message translates to:
  /// **'Open settings'**
  String get background_location_confirm;

  /// Title of the dialog that asks for access to the location in the background, so that recording goes on when the screen is off.
  ///
  /// In en, this message translates to:
  /// **'Keep recording in the background'**
  String get background_location_title;

  /// Trail form: heading above the name, location, description and similar fields.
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

  /// Button that closes a dialog without doing anything. Verb.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// Button that throws away unsaved changes or a recording that was not uploaded. Verb.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get discard;

  /// Question when leaving the trail form or the route planner with a new trail that was never saved. Buttons: 'Cancel' and 'Discard'.
  ///
  /// In en, this message translates to:
  /// **'Discard this trail and its changes?'**
  String get discard_trail_confirm;

  /// Question when leaving the trail form or the route planner with unsaved changes to a trail that already exists. Only the changes are lost. Buttons: 'Cancel' and 'Discard'.
  ///
  /// In en, this message translates to:
  /// **'Discard your changes to this trail?'**
  String get discard_trail_changes_confirm;

  /// Question when leaving the trail form after a recording without saving. The recording itself is kept on the device. Use the same words as 'library' and 'sync_draft'. Buttons: 'Cancel' and 'Discard'.
  ///
  /// In en, this message translates to:
  /// **'Discard your changes? The recording stays in your library as a draft.'**
  String get discard_draft_changes_confirm;

  /// No description provided for @card.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1 {Card} other {Cards}}'**
  String card(num n);

  /// Trail categories such as hiking or cycling. Title of the settings screen for them, and heading in the trail filter.
  ///
  /// In en, this message translates to:
  /// **'Categories'**
  String get categories;

  /// Trail form: label of the field for the type of activity, such as hiking or cycling.
  ///
  /// In en, this message translates to:
  /// **'Category'**
  String get category;

  /// Account settings: opens the form for a new email address. Also the button that submits it. Verb.
  ///
  /// In en, this message translates to:
  /// **'Change email'**
  String get change_email;

  /// Account settings: opens the form for a new password. Also the button that submits it. Verb.
  ///
  /// In en, this message translates to:
  /// **'Change password'**
  String get change_password;

  /// No description provided for @clear_all.
  ///
  /// In en, this message translates to:
  /// **'Clear all'**
  String get clear_all;

  /// Button that closes a panel or a message. Verb, not the adjective 'near'.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// Tab on the trail screen with the comments of other users. Always called with n = 2 there and shown without a number.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1 {Comment} other {Comments}}'**
  String comment(num n);

  /// State of a trail: the user has already hiked or ridden it. Option in the trail form and in the trail filter.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get completed;

  /// Heading above the options 'Completed' and 'Not completed' in the trail form and the trail filter.
  ///
  /// In en, this message translates to:
  /// **'Completion Status'**
  String get completion_status;

  /// Title of the dialog shown before the user's own account is deleted.
  ///
  /// In en, this message translates to:
  /// **'Confirm Deletion'**
  String get confirm_deletion;

  /// Error message after tapping 'Navigate' on a trail.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t start navigation. Check your connection and try again.'**
  String get couldnt_start_navigation;

  /// Error message when starting navigation or a recording while location is switched off on the whole phone.
  ///
  /// In en, this message translates to:
  /// **'Location services are disabled. Please enable GPS to use navigation.'**
  String get location_services_disabled;

  /// Error message when starting navigation or a recording and the user refused access to the location.
  ///
  /// In en, this message translates to:
  /// **'Location permission is required for navigation.'**
  String get location_permission_denied;

  /// Error message when the user refused access to the location for good. 'Settings' means the phone's system settings.
  ///
  /// In en, this message translates to:
  /// **'Location permission is permanently denied. Please enable it in Settings.'**
  String get location_permission_permanently_denied;

  /// Error message when the phone finds no position, on starting a recording or taking a photo during one.
  ///
  /// In en, this message translates to:
  /// **'Unable to determine your location. Please try again.'**
  String get location_unavailable;

  /// Button that copies the link to a trail, a list or a profile. Verb.
  ///
  /// In en, this message translates to:
  /// **'Copy Link'**
  String get copy_link;

  /// Trail form: button that adds a waypoint, a marked point along the trail. Verb.
  ///
  /// In en, this message translates to:
  /// **'Create waypoint'**
  String get create_waypoint;

  /// Sort option for trails and lists: by the date they were created.
  ///
  /// In en, this message translates to:
  /// **'Creation date'**
  String get creation_date;

  /// Label of the field for the password in use now, needed to change the email address or the password.
  ///
  /// In en, this message translates to:
  /// **'Current password'**
  String get current_password;

  /// Account settings: heading above 'Delete Account', for actions that cannot be undone.
  ///
  /// In en, this message translates to:
  /// **'Danger zone'**
  String get danger_zone;

  /// Noun. Used as a sort option ('sort trails by date'), as the heading of the date-range filter sheet, and as the label of the date field in the trail form. A single neutral noun is needed for all three.
  ///
  /// In en, this message translates to:
  /// **'Date'**
  String get date;

  /// Button or menu entry that permanently deletes something, such as a trail, a list, a comment or a waypoint. Verb. See 'remove' for taking something away without deleting it.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// Button in the dialog about background location: go on without allowing it.
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get not_now;

  /// Verb. Menu action that opens a downloaded trail from the library. Not the adjective 'open' and not the opposite of 'closed'.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get open;

  /// Account settings: button that deletes the user's own account, also in the confirmation dialog. Verb.
  ///
  /// In en, this message translates to:
  /// **'Delete Account'**
  String get delete_account;

  /// Question before a trail is deleted from the server.
  ///
  /// In en, this message translates to:
  /// **'Do you really want to delete this trail? This action cannot be undone.'**
  String get delete_trail_confirm;

  /// Message when the user tries to delete a trail that is being sent to the server.
  ///
  /// In en, this message translates to:
  /// **'This trail is uploading right now. Wait for the upload to finish, then try again.'**
  String get delete_blocked_while_uploading;

  /// Question before deleting a trail that exists only on this device.
  ///
  /// In en, this message translates to:
  /// **'Delete this trail? It hasn\'t been uploaded yet, so this can\'t be undone.'**
  String get delete_unsynced_trail_confirm;

  /// Message when the user tries to delete a trail while offline.
  ///
  /// In en, this message translates to:
  /// **'This trail is already on the server. Connect to the internet to delete it.'**
  String get delete_needs_connection;

  /// Label of the text field that describes a trail, a list or a waypoint, and heading above that text. Noun.
  ///
  /// In en, this message translates to:
  /// **'Description'**
  String get description;

  /// Highest level of trail difficulty: easy, moderate, difficult.
  ///
  /// In en, this message translates to:
  /// **'Difficult'**
  String get difficult;

  /// How hard a trail is (easy, moderate, difficult). Label in the trail form, heading in the filter, and sort option.
  ///
  /// In en, this message translates to:
  /// **'Difficulty'**
  String get difficulty;

  /// Menu entry of a trail that shows the way to its start in another map app, and title of the list of these apps. Means route directions, not compass directions or instructions.
  ///
  /// In en, this message translates to:
  /// **'Directions'**
  String get directions;

  /// Length of a trail or of the distance covered so far. Label, filter heading and sort option.
  ///
  /// In en, this message translates to:
  /// **'Distance'**
  String get distance;

  /// Button that saves a trail or a map region on the device for use without internet. Verb.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get download;

  /// Sort option: the time a trail takes.
  ///
  /// In en, this message translates to:
  /// **'Duration'**
  String get duration;

  /// Lowest level of trail difficulty: easy, moderate, difficult.
  ///
  /// In en, this message translates to:
  /// **'Easy'**
  String get easy;

  /// Button or menu entry that opens a trail, a list, a comment or a waypoint for editing. Verb.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get edit;

  /// Message when the user tries to edit an uploaded trail while offline. 'Server copy' means the version stored on the server.
  ///
  /// In en, this message translates to:
  /// **'Editing works on the server copy of this trail. Connect to the internet to edit it.'**
  String get edit_needs_connection;

  /// Title of the form for an existing waypoint, a marked point along a trail.
  ///
  /// In en, this message translates to:
  /// **'Edit Waypoint'**
  String get edit_waypoint;

  /// Adjective appended in parentheses after a comment's timestamp to mark that the comment was changed after posting: '2 hours ago (edited)'. Rendered lowercase.
  ///
  /// In en, this message translates to:
  /// **'edited'**
  String get edited;

  /// Total metres climbed on a trail. Label, filter heading and sort option.
  ///
  /// In en, this message translates to:
  /// **'Elevation Gain'**
  String get elevation_gain;

  /// Total metres descended on a trail. Label, filter heading and sort option.
  ///
  /// In en, this message translates to:
  /// **'Elevation Loss'**
  String get elevation_loss;

  /// Toast after choosing 'Update elevation with terrain data' from the trail or summit log menu when the server has no terrain data for the track. The correction was refused and nothing was changed.
  ///
  /// In en, this message translates to:
  /// **'There is no usable terrain data for this track. Nothing was changed.'**
  String get elevation_no_terrain_data;

  /// Chart of the height along a trail. Button during navigation and heading on the trail's map.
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

  /// Label of a field for an email address. On the login screen it follows 'Username' and a slash: 'Username/Email'.
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get email;

  /// Error message on the registration screen.
  ///
  /// In en, this message translates to:
  /// **'This email address is already in use.'**
  String get email_not_unique;

  /// Short message after the email address was changed.
  ///
  /// In en, this message translates to:
  /// **'Email updated'**
  String get email_updated;

  /// Error message after a trail could not be deleted.
  ///
  /// In en, this message translates to:
  /// **'Error deleting trail'**
  String get error_deleting_trail;

  /// Shown during navigation in place of the elevation profile when the trail's track cannot be read.
  ///
  /// In en, this message translates to:
  /// **'Error reading file'**
  String get error_reading_file;

  /// Error message on the settings screens when a change could not be saved.
  ///
  /// In en, this message translates to:
  /// **'Error saving settings'**
  String get error_saving_settings;

  /// Error message when a trail, recording or planned route could not be saved.
  ///
  /// In en, this message translates to:
  /// **'Error saving trail'**
  String get error_saving_trail;

  /// Error message in the form for changing the password.
  ///
  /// In en, this message translates to:
  /// **'Error updating password'**
  String get error_updating_password;

  /// No description provided for @explore.
  ///
  /// In en, this message translates to:
  /// **'Explore'**
  String get explore;

  /// Button in the dialog shown when leaving navigation or a recording: leave without saving. Verb.
  ///
  /// In en, this message translates to:
  /// **'Exit'**
  String get exit_navigation;

  /// Question in the dialog shown when leaving navigation. Goes back to the screen of the trail.
  ///
  /// In en, this message translates to:
  /// **'Stop navigation and return to the trail?'**
  String get stop_navigation_confirm;

  /// Button that ends the recording of a trail. Verb.
  ///
  /// In en, this message translates to:
  /// **'Stop recording'**
  String get stop_recording;

  /// Question in the dialog shown when leaving a recording.
  ///
  /// In en, this message translates to:
  /// **'Stop recording?'**
  String get stop_recording_confirm;

  /// Button on the map after moving it: looks for trails in the visible part of the map.
  ///
  /// In en, this message translates to:
  /// **'Search this area'**
  String get search_this_area;

  /// Hint above the category chips on the trail filter screen. A long press removes a category from the selection.
  ///
  /// In en, this message translates to:
  /// **'Press and hold to deselect a category'**
  String get filter_category_deselect_hint;

  /// Trail filter: hint in the field for choosing tags, keywords attached to trails. Verb: 'filter by tags'.
  ///
  /// In en, this message translates to:
  /// **'Filter tags'**
  String get filter_tags;

  /// Title of the screen with the trail filters. Verb.
  ///
  /// In en, this message translates to:
  /// **'Filter trails'**
  String get filter_trails;

  /// Used two ways. (1) Noun: label of the last row in the trail's waypoint timeline, marking the end of the trail. (2) Tooltip on the route planner's confirm action, meaning 'finish planning this route'. Prefer wording that carries both, or the noun sense if it must be one.
  ///
  /// In en, this message translates to:
  /// **'Finish'**
  String get finish;

  /// Route planner: explains why the finish button is disabled. Anchors are the points the user sets on the map to shape the route.
  ///
  /// In en, this message translates to:
  /// **'Add at least 2 anchors to finish your route.'**
  String get finish_disabled_hint;

  /// Button on another user's profile: follow this person. Verb.
  ///
  /// In en, this message translates to:
  /// **'Follow'**
  String get follow;

  /// People who follow a user. Label next to their number on the profile, and title of the list.
  ///
  /// In en, this message translates to:
  /// **'Followers'**
  String get followers;

  /// People a user follows. Label next to their number on the profile, title of the list, and the button on a profile the user already follows.
  ///
  /// In en, this message translates to:
  /// **'Following'**
  String get following;

  /// Trail form, under the waypoints: button that creates waypoints from photos, using the location stored in them.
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

  /// Settings: system of units with miles and feet.
  ///
  /// In en, this message translates to:
  /// **'Imperial'**
  String get imperial;

  /// On a profile, followed by the date the user registered: 'Joined 3/12/2026'. The date is added in code.
  ///
  /// In en, this message translates to:
  /// **'Joined'**
  String get joined;

  /// Settings: the app's language. Also inserted into 'language_and_units' as the first part of 'Language & Units'.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// Label of the field for the geographic latitude of a waypoint.
  ///
  /// In en, this message translates to:
  /// **'Latitude'**
  String get latitude;

  /// Trail filter: heading above the filter by whether the user liked a trail.
  ///
  /// In en, this message translates to:
  /// **'Like Status'**
  String get like_status;

  /// Adjective. Filter toggle that narrows the list to trails you have liked.
  ///
  /// In en, this message translates to:
  /// **'Liked'**
  String get liked;

  /// Sort option: by the number of likes of a trail. Noun.
  ///
  /// In en, this message translates to:
  /// **'Likes'**
  String get likes;

  /// A list is a collection of trails. Used as a navigation tab, title and heading, always with n = 2 and without a number.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1 {List} other {Lists}}'**
  String list(num n);

  /// Trail form: label of the field for the place where the trail is, such as a town or region.
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get location;

  /// Search: category of results for places such as towns and mountains, next to trails, lists and users.
  ///
  /// In en, this message translates to:
  /// **'Locations'**
  String get locations;

  /// Button on the map that moves it to the user's current position. Read out by screen readers. Verb.
  ///
  /// In en, this message translates to:
  /// **'Center on my location'**
  String get center_on_my_location;

  /// Title of the system notification while the app uses the location. This is the name of the app: do not translate it, and keep it in lower case.
  ///
  /// In en, this message translates to:
  /// **'wanderer'**
  String get location_tracking_notification_title;

  /// Text of the system notification while a trail is being recorded.
  ///
  /// In en, this message translates to:
  /// **'Recording your trail'**
  String get location_tracking_notification_text;

  /// Text of the system notification during navigation. {trail} is the name of the trail being followed.
  ///
  /// In en, this message translates to:
  /// **'Navigating {trail}'**
  String location_tracking_notification_text_navigating(String trail);

  /// Link on the login screen, and heading of the screen for resetting the password.
  ///
  /// In en, this message translates to:
  /// **'Forgot your password?'**
  String get forgot_password;

  /// Explains, above the email field, what happens on the screen for resetting the password.
  ///
  /// In en, this message translates to:
  /// **'We will send a link to your email address that lets you set a new password.'**
  String get forgot_password_text;

  /// Button that requests the email for setting a new password. Verb.
  ///
  /// In en, this message translates to:
  /// **'Send link'**
  String get forgot_password_send;

  /// Error message when the email for setting a new password could not be requested.
  ///
  /// In en, this message translates to:
  /// **'The email could not be requested. Check your connection and try again.'**
  String get forgot_password_error;

  /// Heading after the email for setting a new password was requested.
  ///
  /// In en, this message translates to:
  /// **'Check your inbox'**
  String get forgot_password_sent_title;

  /// Shown after requesting a password reset. The server does not reveal whether the account exists, so this must not claim that an email was sent.
  ///
  /// In en, this message translates to:
  /// **'If there is an account for {email} on {server}, you will get an email shortly. Open the link in it to set a new password, then log in here.'**
  String forgot_password_sent_text(String email, String server);

  /// Small text below the message that the email for setting a new password is on its way.
  ///
  /// In en, this message translates to:
  /// **'Nothing arrived? Check your spam folder. If it is not there either, ask the administrator of your server.'**
  String get forgot_password_sent_hint;

  /// Button that goes back to the email field after requesting a new password. 'Address' means an email address.
  ///
  /// In en, this message translates to:
  /// **'Use another address'**
  String get forgot_password_other_address;

  /// Button that goes from the screen for resetting the password back to the login screen.
  ///
  /// In en, this message translates to:
  /// **'Back to login'**
  String get back_to_login;

  /// Button that signs the user in, also on the welcome screen.
  ///
  /// In en, this message translates to:
  /// **'Login'**
  String get login;

  /// Settings: button that signs the user out, also in the confirmation dialog.
  ///
  /// In en, this message translates to:
  /// **'Logout'**
  String get logout;

  /// Label of the field for the geographic longitude of a waypoint.
  ///
  /// In en, this message translates to:
  /// **'Longitude'**
  String get longitude;

  /// Noun. Button that goes back from a list of trails to the map, and heading above the map of a list.
  ///
  /// In en, this message translates to:
  /// **'Map'**
  String get map;

  /// Settings: system of units with kilometres and metres.
  ///
  /// In en, this message translates to:
  /// **'Metric'**
  String get metric;

  /// Middle level of trail difficulty: easy, moderate, difficult. Adjective, not the verb for moderating comments.
  ///
  /// In en, this message translates to:
  /// **'Moderate'**
  String get moderate;

  /// Settings: entry that opens the account settings.
  ///
  /// In en, this message translates to:
  /// **'My Account'**
  String get my_account;

  /// Notification before a turn, on the line below an instruction such as 'Turn left': 'in 200 m'. {distance} already contains the unit.
  ///
  /// In en, this message translates to:
  /// **'in {distance}'**
  String in_distance(String distance);

  /// Noun. Used as a sort option ('sort by name') and as the label of the trail name field in the trail form.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get name;

  /// Button that starts navigation along a trail. Verb.
  ///
  /// In en, this message translates to:
  /// **'Navigate'**
  String get navigate;

  /// Label of the field for the new password in the account settings.
  ///
  /// In en, this message translates to:
  /// **'New password'**
  String get new_password;

  /// Short message after the password was changed.
  ///
  /// In en, this message translates to:
  /// **'The new password has been set'**
  String get new_password_success;

  /// Heading above the ways to create a trail, and button that starts a new one. A trail that is new, not the verb.
  ///
  /// In en, this message translates to:
  /// **'New Trail'**
  String get new_trail;

  /// Create screen: opens the planner, where a route is drawn on the map. Verb.
  ///
  /// In en, this message translates to:
  /// **'Open trail planner'**
  String get trail_source_planner;

  /// Create screen: text below 'Open trail planner'.
  ///
  /// In en, this message translates to:
  /// **'Draw a new route on the map, waypoint by waypoint.'**
  String get trail_source_planner_description;

  /// Create screen: records a trail with GPS while the user is moving. Verb.
  ///
  /// In en, this message translates to:
  /// **'Record trail'**
  String get trail_source_record;

  /// Create screen: text below 'Record trail'.
  ///
  /// In en, this message translates to:
  /// **'Track your live coordinates and log your journey in real-time.'**
  String get trail_source_record_description;

  /// Create screen: creates a trail from a file, such as GPX. Verb.
  ///
  /// In en, this message translates to:
  /// **'Import file'**
  String get trail_source_import;

  /// Create screen: text below 'Import file'. The names of the file formats stay as they are.
  ///
  /// In en, this message translates to:
  /// **'Upload GPX, KML, KMZ, TCX or FIT files directly from your device storage.'**
  String get trail_source_import_description;

  /// Error message when a trail file cannot be read or has an unsupported format.
  ///
  /// In en, this message translates to:
  /// **'Could not import file'**
  String get trail_source_import_error;

  /// Shown when the user picks a non-GPX file for import while offline. Names the formats that need a connection and points at GPX as the offline-capable alternative.
  ///
  /// In en, this message translates to:
  /// **'Only GPX files can be imported offline'**
  String get trail_source_offline_import_error;

  /// Shown in the comments tab of a trail without comments.
  ///
  /// In en, this message translates to:
  /// **'No comments so far'**
  String get no_comments_so_far;

  /// Shown in the summit book of a trail without entries.
  ///
  /// In en, this message translates to:
  /// **'No data'**
  String get no_data;

  /// Shown on the trail screen in place of the description when the trail has none.
  ///
  /// In en, this message translates to:
  /// **'No description for now'**
  String get no_description_for_now;

  /// Option in the trail editor to leave a trail ungraded and in difficulty filters to include ungraded trails.
  ///
  /// In en, this message translates to:
  /// **'Not specified'**
  String get no_difficulty;

  /// Error message when a photo without a stored location is chosen to set the position of a waypoint.
  ///
  /// In en, this message translates to:
  /// **'No GPS data found in this photo.'**
  String get no_gps_data_in_image;

  /// Trail filter by completion: show both completed and not completed trails.
  ///
  /// In en, this message translates to:
  /// **'No preference'**
  String get no_preference;

  /// Shown when a search or filter has no results.
  ///
  /// In en, this message translates to:
  /// **'No trails found'**
  String get no_trails_found;

  /// State of a trail: the user has not hiked or ridden it yet. Option in the trail form and in the trail filter.
  ///
  /// In en, this message translates to:
  /// **'Not completed'**
  String get not_completed;

  /// Title of the list of notifications, button on the profile that opens it, and entry in the settings.
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get notifications;

  /// Privacy settings: option for new trails and lists that only the user can see. The opposite is 'Public'.
  ///
  /// In en, this message translates to:
  /// **'Only me'**
  String get only_me;

  /// Divider word between the email login form and the OAuth provider buttons on the login screen.
  ///
  /// In en, this message translates to:
  /// **'or'**
  String get or;

  /// Text below 'Nothing saved yet' on the user's own list of trails.
  ///
  /// In en, this message translates to:
  /// **'Trails you record or save offline appear here, and upload automatically once you\'re back online.'**
  String get own_trails_empty_body;

  /// Heading on the user's own list of trails when it is empty.
  ///
  /// In en, this message translates to:
  /// **'Nothing saved yet'**
  String get own_trails_empty_title;

  /// Notice at the top of the user's own list of trails while the device is offline.
  ///
  /// In en, this message translates to:
  /// **'Offline — showing only trails on this device.'**
  String get own_trails_offline_banner;

  /// Label of the profile trail count card when the count comes from local storage (unsynced captures plus downloaded trails) because the device is offline.
  ///
  /// In en, this message translates to:
  /// **'Trails (on device)'**
  String get trails_on_device;

  /// Button that pauses navigation or a recording. Verb. The opposite is 'Resume'.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get pause;

  /// Label of the password field on the login and registration screens.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get password;

  /// Label of the field where the new password is typed a second time. Verb.
  ///
  /// In en, this message translates to:
  /// **'Confirm password'**
  String get password_confirm;

  /// Error message when the new password and its repetition differ.
  ///
  /// In en, this message translates to:
  /// **'Passwords must match'**
  String get passwords_must_match;

  /// Message after saving a trail when some of its photos could not be stored on the device. {count} is the number of photos.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {Trail saved, but 1 photo couldn\'t be saved.} other {Trail saved, but {count} photos couldn\'t be saved.}}'**
  String photo_copy_failed_toast(num count);

  /// Heading above the photos and videos of a trail or waypoint, and in the export. Also the name of the folder in an exported ZIP file, so avoid characters that are not allowed in file names.
  ///
  /// In en, this message translates to:
  /// **'Photos & Videos'**
  String get photos;

  /// Message when creating waypoints from photos: {count} photos have no stored location and were left out.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {1 photo skipped — no GPS data} other {{count} photos skipped — no GPS data}}'**
  String photos_skipped_no_gps(num count);

  /// Title and entry of the privacy settings, and label of the choice between 'Private' and 'Public' in the trail and list forms.
  ///
  /// In en, this message translates to:
  /// **'Privacy'**
  String get privacy;

  /// Visible only to the user and the people it is shared with. State of a trail, list or account. The opposite is 'Public'.
  ///
  /// In en, this message translates to:
  /// **'Private'**
  String get private;

  /// Navigation tab that opens the user's own profile. Noun.
  ///
  /// In en, this message translates to:
  /// **'Profile'**
  String get profile;

  /// Visible to everyone. State of a trail, list or account. The opposite is 'Private'. Adjective.
  ///
  /// In en, this message translates to:
  /// **'Public'**
  String get public;

  /// Text below 'You've arrived' at the end of navigation, on the screen and in a notification.
  ///
  /// In en, this message translates to:
  /// **'You\'ve reached the end of the trail.'**
  String get reached_end_of_trail;

  /// Button that creates a new account, also on the welcome screen. Verb.
  ///
  /// In en, this message translates to:
  /// **'Register'**
  String get register;

  /// Hint above the photos in a form, for when there are several.
  ///
  /// In en, this message translates to:
  /// **'Long-press and drag to reorder photos.'**
  String get reorder_photos_hint;

  /// Verb. Button that clears every active filter back to its default. Not 'restart' and not 'reset password'.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get reset;

  /// Button that continues a paused or interrupted navigation or recording. Verb, not the noun for a CV. The opposite is 'Pause'.
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get resume;

  /// Question when the app starts and navigation was interrupted. {trail} is the name of the trail.
  ///
  /// In en, this message translates to:
  /// **'Resume navigation on {trail}?'**
  String resume_navigation_prompt(String trail);

  /// Question when the app starts and a recording was interrupted.
  ///
  /// In en, this message translates to:
  /// **'Resume recording?'**
  String get resume_recording_prompt;

  /// Heading above the map on the trail screen. Always called with n = 1 there and shown without a number.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1 {Route} other {Routes}}'**
  String route(num n);

  /// Option for a track: moves it onto the nearest roads and paths. Not related to following people.
  ///
  /// In en, this message translates to:
  /// **'Follow roads'**
  String get follow_roads;

  /// Text below the option 'Follow roads' for a new track, such as a recording. 'Snap' means to move the line onto the road.
  ///
  /// In en, this message translates to:
  /// **'Snap the recorded path to the nearest roads and trails.'**
  String get follow_roads_description;

  /// Text below the option 'Follow roads' for a track that is already saved. 'Snap' means to move the line onto the road.
  ///
  /// In en, this message translates to:
  /// **'Snap the saved track to the nearest roads and trails. Its elevation is replaced with values from the map.'**
  String get follow_roads_saved_description;

  /// Option for a track: replaces the elevation measured by GPS with values from the map. 'Heights' means elevation above sea level.
  ///
  /// In en, this message translates to:
  /// **'Recalculate heights'**
  String get recalculate_heights;

  /// Text below the option 'Recalculate heights'.
  ///
  /// In en, this message translates to:
  /// **'Replace recorded GPS elevation with more accurate values from the map.'**
  String get recalculate_heights_description;

  /// Text below the option 'Recalculate heights' when the server does it later, during the upload.
  ///
  /// In en, this message translates to:
  /// **'The server replaces the elevation with values from the map when the trail is uploaded.'**
  String get recalculate_heights_on_upload;

  /// Text below the option 'Recalculate heights' while 'Follow roads' is on. Use the same wording as in 'follow_roads'.
  ///
  /// In en, this message translates to:
  /// **'Always on with Follow roads: snapped points have no elevation of their own.'**
  String get recalculate_heights_follow_roads;

  /// Message after saving a trail when 'Recalculate heights' did not work.
  ///
  /// In en, this message translates to:
  /// **'Trail saved, but the elevation could not be updated.'**
  String get trail_saved_elevation_failed;

  /// Error message when 'Follow roads' or 'Recalculate heights' could not be applied to a track.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t adjust the track. Check your connection and try again.'**
  String get track_transform_failed;

  /// Button that saves changes or a file. Verb.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// Button at the end of navigation or a recording: keeps the recorded track as a trail. Verb.
  ///
  /// In en, this message translates to:
  /// **'Save track'**
  String get save_track;

  /// Hint in search fields and on the search bar of the map. Verb.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get search;

  /// Hint in the field of the global search.
  ///
  /// In en, this message translates to:
  /// **'Search for trails, lists, places'**
  String get search_for_trails_places;

  /// Hint in an empty date field.
  ///
  /// In en, this message translates to:
  /// **'Select date'**
  String get select_date;

  /// Title of the app's settings screen.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// Notification settings: name of a kind of notification that can be switched on or off. Sent when somebody writes the user's name with @ in a comment.
  ///
  /// In en, this message translates to:
  /// **'Someone mentioned you in a comment'**
  String get settings_notification_comment_mention;

  /// Notification settings: name of a kind of notification that can be switched on or off. A list is a collection of trails.
  ///
  /// In en, this message translates to:
  /// **'Someone shared a list with you'**
  String get settings_notification_list_share;

  /// Notification settings: name of a kind of notification that can be switched on or off.
  ///
  /// In en, this message translates to:
  /// **'You have a new follower'**
  String get settings_notification_new_follower;

  /// Notification settings: name of a kind of notification that can be switched on or off. A summit log is an entry in a trail's summit book.
  ///
  /// In en, this message translates to:
  /// **'Someone created a summit log on your trail'**
  String get settings_notification_summit_log_create;

  /// Notification settings: name of a kind of notification that can be switched on or off. Sent when somebody writes the user's name with @ in a summit book entry.
  ///
  /// In en, this message translates to:
  /// **'Someone mentioned you in a summit log'**
  String get settings_notification_summit_log_mention;

  /// Notification settings: name of a kind of notification that can be switched on or off.
  ///
  /// In en, this message translates to:
  /// **'Someone left a comment on your trail'**
  String get settings_notification_trail_comment;

  /// Notification settings: name of a kind of notification that can be switched on or off.
  ///
  /// In en, this message translates to:
  /// **'Someone liked your trail'**
  String get settings_notification_trail_like;

  /// Notification settings: name of a kind of notification that can be switched on or off. Sent when somebody writes the user's name with @ in the description of a trail.
  ///
  /// In en, this message translates to:
  /// **'Someone mentioned you in a trail'**
  String get settings_notification_trail_mention;

  /// Notification settings: name of a kind of notification that can be switched on or off.
  ///
  /// In en, this message translates to:
  /// **'Someone shared a trail with you'**
  String get settings_notification_trail_share;

  /// Privacy settings: explains the option 'Private' for the account.
  ///
  /// In en, this message translates to:
  /// **'Only you can see your profile. You will not appear in search results. Other users cannot follow you or share trails with you. You can still publish trails or lists.'**
  String get settings_privacy_account_private;

  /// Privacy settings: explains the option 'Public' for the account.
  ///
  /// In en, this message translates to:
  /// **'Everyone can see your profile. You appear in search results. Other users can follow you and share trails with you.'**
  String get settings_privacy_account_public;

  /// Privacy settings: explains the option 'Only me' for new lists.
  ///
  /// In en, this message translates to:
  /// **'Your lists are private by default. No one except you will be able to see them. You can change this setting at any point for individual lists.'**
  String get settings_privacy_lists_private;

  /// Privacy settings: explains the option 'Public' for new lists.
  ///
  /// In en, this message translates to:
  /// **'Your lists are public by default. Everyone will be able to see them. You can change this setting at any point for individual lists.'**
  String get settings_privacy_lists_public;

  /// Privacy settings: explains the option 'Only me' for new trails.
  ///
  /// In en, this message translates to:
  /// **'Your trails are private by default. No one except you will be able to see them. You can change this setting at any point for individual trails.'**
  String get settings_privacy_trails_private;

  /// Privacy settings: explains the option 'Public' for new trails.
  ///
  /// In en, this message translates to:
  /// **'Your trails are public by default. Everyone will be able to see them. You can change this setting at any point for individual trails.'**
  String get settings_privacy_trails_public;

  /// Button or menu entry for sharing a trail, a list, a profile or an exported file. Verb.
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get share;

  /// Title of the screen with the link to the user's own profile, and button that opens it. Verb.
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

  /// Menu entry of a trail that shows it on the map. Verb.
  ///
  /// In en, this message translates to:
  /// **'Show on map'**
  String get show_on_map;

  /// Text of the dialog before signing out while trails are waiting to be uploaded. {count} is the number of these trails.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {You have 1 trail not uploaded yet. Signing out won\'t delete it — it\'ll be here when you sign back in — but it won\'t upload until then.} other {You have {count} trails not uploaded yet. Signing out won\'t delete them — they\'ll be here when you sign back in — but they won\'t upload until then.}}'**
  String signout_unsynced_warning(num count);

  /// The slogan of wanderer on the login and registration screens. Should sound natural: three short sentences.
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

  /// Tab on the trail screen where people record that they completed the trail, like the book on a mountain top. Also an option in the export and a name in the exported ZIP file.
  ///
  /// In en, this message translates to:
  /// **'Summit Book'**
  String get summit_book;

  /// Question before deleting a recording that exists only on this device.
  ///
  /// In en, this message translates to:
  /// **'Delete this recording? It hasn\'t been uploaded anywhere.'**
  String get sync_discard_draft_confirm;

  /// Label on a trail that is stored only on this device and has not been sent to the server. Noun, keep it short.
  ///
  /// In en, this message translates to:
  /// **'Draft'**
  String get sync_draft;

  /// Label on a trail that could not be sent to the server. Tapping it tries again. Keep it short.
  ///
  /// In en, this message translates to:
  /// **'Upload failed · Tap to retry'**
  String get sync_failed;

  /// Label on a trail that will be sent to the server later. Keep it short.
  ///
  /// In en, this message translates to:
  /// **'Waiting to upload'**
  String get sync_pending;

  /// Trail screen: text below 'Upload failed'.
  ///
  /// In en, this message translates to:
  /// **'The upload didn\'t go through. Try again.'**
  String get sync_section_failed_body;

  /// Trail screen: text below 'Waiting to upload' while the device is online. The subject is the trail.
  ///
  /// In en, this message translates to:
  /// **'Uploads automatically in a moment.'**
  String get sync_section_pending_online_body;

  /// Trail screen: text below 'Uploading…'.
  ///
  /// In en, this message translates to:
  /// **'Sending this trail to your server.'**
  String get sync_section_uploading_body;

  /// Trail screen: text below 'Not uploaded yet'.
  ///
  /// In en, this message translates to:
  /// **'This recording is only on this device.'**
  String get sync_section_draft_body;

  /// Trail screen: heading for a trail that is stored only on this device.
  ///
  /// In en, this message translates to:
  /// **'Not uploaded yet'**
  String get sync_section_draft_title;

  /// Trail screen: heading when the trail could not be sent to the server.
  ///
  /// In en, this message translates to:
  /// **'Upload failed'**
  String get sync_section_failed_title;

  /// Trail screen: text below 'Waiting to upload' while the device is offline. The subject is the trail.
  ///
  /// In en, this message translates to:
  /// **'Uploads when you\'re back online'**
  String get sync_section_pending_offline_body;

  /// Trail screen: button that tries a failed upload again. Verb.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get sync_section_retry;

  /// Trail screen: button that sends a trail stored only on this device to the server. Verb.
  ///
  /// In en, this message translates to:
  /// **'Upload'**
  String get sync_section_upload;

  /// Trail screen: button that starts a waiting upload at once. Verb.
  ///
  /// In en, this message translates to:
  /// **'Upload now'**
  String get sync_section_upload_now;

  /// Label and heading on a trail that is being sent to the server right now.
  ///
  /// In en, this message translates to:
  /// **'Uploading…'**
  String get sync_uploading;

  /// Keywords attached to a trail. Label in the trail form and heading in the trail filter.
  ///
  /// In en, this message translates to:
  /// **'Tags'**
  String get tags;

  /// Appearance settings: dark colours.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get theme_dark;

  /// Appearance settings: light colours. The opposite of dark, not of heavy.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get theme_light;

  /// Appearance settings: use light or dark colours like the phone does.
  ///
  /// In en, this message translates to:
  /// **'Follow system'**
  String get theme_system;

  /// Label above the time spent moving, without breaks, during navigation or a recording. Little space: keep it short.
  ///
  /// In en, this message translates to:
  /// **'Time in Motion'**
  String get time_in_motion;

  /// Shown after a number added in code ('12 Trails'). Also a navigation tab, title and heading without a number, then with n = 2.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1 {Trail} other {Trails}}'**
  String trail(num n);

  /// Short message after a trail was saved.
  ///
  /// In en, this message translates to:
  /// **'Trail saved successfully'**
  String get trail_saved_successfully;

  /// Shown instead of a trail whose copy on the device was deleted.
  ///
  /// In en, this message translates to:
  /// **'This trail is no longer on this device.'**
  String get trail_not_on_this_device;

  /// Message when a trail was uploaded while the user was editing it, so this form can no longer save it.
  ///
  /// In en, this message translates to:
  /// **'This trail finished uploading. Re-open it from your trails to keep editing.'**
  String get trail_uploaded_reopen_to_edit;

  /// Message after saving a trail when some of its waypoints were not saved.
  ///
  /// In en, this message translates to:
  /// **'Trail saved, but some waypoints failed to save'**
  String get some_waypoints_failed_to_save;

  /// Units of measurement. Inserted into 'language_and_units' as the second part of 'Language & Units'.
  ///
  /// In en, this message translates to:
  /// **'Units'**
  String get units;

  /// Item in the three-dot menu of a trail (below 'Edit') and of the user's own summit log cards. Replaces the track's stored elevation gain and loss with values computed from terrain data.
  ///
  /// In en, this message translates to:
  /// **'Update elevation with terrain data'**
  String get update_elevation_with_terrain_data;

  /// Search: category of results for people, next to trails, lists and locations.
  ///
  /// In en, this message translates to:
  /// **'Users'**
  String get users;

  /// Label of the field for the user name. On the login screen it is followed by a slash and 'Email': 'Username/Email'.
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get username;

  /// Error message on the registration screen.
  ///
  /// In en, this message translates to:
  /// **'This username is already taken. Please try another.'**
  String get username_not_unique;

  /// Trail filter: heading above the options 'Public' and 'Private'.
  ///
  /// In en, this message translates to:
  /// **'Visibility status'**
  String get visibilty_status;

  /// Noun naming a notification delivery channel: notifications listed in the app and on the web, as opposed to those sent by email. Appears as a toggle label under each notification type.
  ///
  /// In en, this message translates to:
  /// **'App and web'**
  String get web;

  /// Marked points along a trail. Heading in the trail form (n = 2), and in the singular (n = 1) the name of a waypoint without one, sometimes followed by a number: 'Waypoint 3'.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1 {Waypoint} other {Waypoints}}'**
  String waypoints(num n);

  /// Sentence fragment on the welcome screen, followed by the untranslated product name: 'Welcome to wanderer'. Keep it as a fragment; the brand name is appended in code and must not be included in the translation.
  ///
  /// In en, this message translates to:
  /// **'Welcome to'**
  String get welcome_to;

  /// Error message on the login screen.
  ///
  /// In en, this message translates to:
  /// **'Wrong username or password'**
  String get wrong_username_or_password;

  /// Error message when signing in with another service, such as Google or GitHub, that the server no longer offers.
  ///
  /// In en, this message translates to:
  /// **'This server no longer offers this sign-in option.'**
  String get oauth_provider_unavailable;

  /// Error message when signing in with another service, such as Google or GitHub, after too many tries.
  ///
  /// In en, this message translates to:
  /// **'Too many sign-in attempts from your network. Try again in a minute.'**
  String get oauth_login_rate_limited;

  /// Error message when signing in with another service, such as Google or GitHub, after too many tries. {seconds} is the time to wait.
  ///
  /// In en, this message translates to:
  /// **'Too many sign-in attempts from your network. Try again in {seconds, plural, =1{1 second} other{{seconds} seconds}}.'**
  String oauth_login_rate_limited_seconds(int seconds);

  /// Error message when signing in with another service, such as Google or GitHub.
  ///
  /// In en, this message translates to:
  /// **'The server is temporarily unavailable. Try signing in again later.'**
  String get oauth_login_server_unavailable;

  /// Error message when signing in with another service, such as Google or GitHub. 'Update the app' means installing a newer version of wanderer.
  ///
  /// In en, this message translates to:
  /// **'The server could not start this sign-in. Try again, and update the app if it keeps failing.'**
  String get oauth_login_rejected;

  /// Heading of the notice that the app does not work with the chosen server.
  ///
  /// In en, this message translates to:
  /// **'Server not supported'**
  String get server_incompatible_title;

  /// Text of the notice that the app does not work with the version of the chosen server.
  ///
  /// In en, this message translates to:
  /// **'This server runs a version of wanderer that the app does not support. Signing in becomes possible once it is updated.'**
  String get server_incompatible;

  /// Part of the notice that the app does not work with the chosen server. {version} is a version number.
  ///
  /// In en, this message translates to:
  /// **'Server version: {version}'**
  String server_incompatible_version(String version);

  /// Button in the notice that the app does not work with the chosen server. Opens the instructions on the website.
  ///
  /// In en, this message translates to:
  /// **'How to update the server'**
  String get server_incompatible_docs;

  /// Heading at the end of navigation, on the screen and in a notification.
  ///
  /// In en, this message translates to:
  /// **'You\'ve arrived'**
  String get you_have_arrived;

  /// Category settings: title of the dialog before switching off a category that some of the user's trails use.
  ///
  /// In en, this message translates to:
  /// **'Hide this category?'**
  String get settings_categories_confirm_disable_title;

  /// Category settings: title of the dialog before switching off a subcategory that some of the user's trails use.
  ///
  /// In en, this message translates to:
  /// **'Hide this subcategory?'**
  String get settings_categories_confirm_disable_subcategory_title;

  /// Category settings: text of the dialog before switching off a category or subcategory. {count} is the number of the user's trails in it.
  ///
  /// In en, this message translates to:
  /// **'{count} of your trails use this category. They will stay published but this filter will be hidden.'**
  String settings_categories_confirm_disable_body(int count);

  /// Category settings: button in the dialog that shows the user's trails in this category. Verb.
  ///
  /// In en, this message translates to:
  /// **'View trails'**
  String get settings_categories_confirm_view_trails;

  /// Category settings: button in the dialog that switches the category off all the same. Verb.
  ///
  /// In en, this message translates to:
  /// **'Disable anyway'**
  String get settings_categories_confirm_disable_confirm;

  /// Category settings: heading when a category has no subcategories.
  ///
  /// In en, this message translates to:
  /// **'No subcategories'**
  String get settings_categories_empty_title;

  /// Category settings: text below 'No subcategories'.
  ///
  /// In en, this message translates to:
  /// **'This category has no subcategories to configure.'**
  String get settings_categories_empty_body;

  /// Category settings: explanation above the list of categories.
  ///
  /// In en, this message translates to:
  /// **'Categories control which trail types you see and in what order. Turn one off to hide it as a filter — your trails stay published, they just won\'t appear under that category. Tap a category to manage its subcategories individually.\n\nTo change the order, press and hold a row, then drag it to a new position. The order you set here is reflected everywhere categories are shown.'**
  String get settings_categories_reorder_hint;

  /// Heading of the general error screen.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong'**
  String get something_went_wrong;

  /// Error screen: section that can be opened to see the technical error message.
  ///
  /// In en, this message translates to:
  /// **'Technical Details'**
  String get technical_details;

  /// Text editor: button that adds a web link to the text, and title of its dialog. Noun.
  ///
  /// In en, this message translates to:
  /// **'Link'**
  String get link;

  /// Text editor: label of the field for the web address of a link.
  ///
  /// In en, this message translates to:
  /// **'URL'**
  String get url;

  /// Text editor: option for a link. 'Tab' means a tab of a web browser. Verb.
  ///
  /// In en, this message translates to:
  /// **'Open in new tab'**
  String get open_in_new_tab;

  /// Takes something away without deleting the original, such as a downloaded copy, a link in a text, a trail from a list or a person something is shared with. Verb. See 'delete'.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get remove;

  /// Text of the dialog before the downloaded copy of a trail is removed from the device.
  ///
  /// In en, this message translates to:
  /// **'This removes the downloaded copy from this device. The trail itself is not deleted — you\'ll need to download it again to use it offline.'**
  String get remove_download_confirm_body;

  /// Verb. Confirm button in the rich text editor's link dialog — applies the entered link to the selected text.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get apply;

  /// Route planner: shown in place of the elevation profile. Anchors are the points the user sets on the map to shape the route.
  ///
  /// In en, this message translates to:
  /// **'Add at least 2 anchors to see the elevation profile.'**
  String get add_at_least_2_anchors_hint;

  /// Route planner: button that swaps the start and the end of the route. Verb.
  ///
  /// In en, this message translates to:
  /// **'Reverse direction'**
  String get reverse_direction;

  /// Route planner: button that deletes all points of the route. Verb.
  ///
  /// In en, this message translates to:
  /// **'Delete all'**
  String get delete_all;

  /// Route planner: switch for calculating the way between the points along roads and paths. When off, the points are joined by straight lines.
  ///
  /// In en, this message translates to:
  /// **'Auto-routing'**
  String get auto_routing;

  /// Route planner: text below 'Auto-routing'. Anchors are the points the user sets on the map to shape the route.
  ///
  /// In en, this message translates to:
  /// **'Automatically follow roads and paths between anchors.'**
  String get auto_routing_hint;

  /// Route planner: heading above the ways to travel, such as hiking or cycling. Not a user profile.
  ///
  /// In en, this message translates to:
  /// **'Travel profile'**
  String get travel_profile;

  /// Shown in place of the elevation chart when a trail has too few points with elevation. The track itself may still exist.
  ///
  /// In en, this message translates to:
  /// **'No elevation data'**
  String get no_elevation_data;

  /// Marks a trail that is downloaded to the device, and filter for such trails.
  ///
  /// In en, this message translates to:
  /// **'Available offline'**
  String get available_offline;

  /// Shown when a search for lists has no results. A list is a collection of trails.
  ///
  /// In en, this message translates to:
  /// **'No lists found'**
  String get no_lists_found;

  /// Hint in the search field for lists, which are collections of trails. Verb.
  ///
  /// In en, this message translates to:
  /// **'Search lists…'**
  String get search_lists;

  /// Hint in the search field for places such as towns and mountains. Verb.
  ///
  /// In en, this message translates to:
  /// **'Search for a location'**
  String get search_for_a_location;

  /// Shown when a search has no results. {query} is the text the user typed.
  ///
  /// In en, this message translates to:
  /// **'No results for \"{query}\"'**
  String no_results_for_query(String query);

  /// Button label that opens the filter options for a trail collection. Verb or noun, whichever reads better as a short button.
  ///
  /// In en, this message translates to:
  /// **'Filter'**
  String get filter;

  /// Shown on a profile without a bio (a short text about oneself).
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

  /// Button on the user's own empty list of followed people. Opens the search. Verb.
  ///
  /// In en, this message translates to:
  /// **'Find people'**
  String get find_people;

  /// Heading on another user's list of trails when it is empty.
  ///
  /// In en, this message translates to:
  /// **'No public trails yet'**
  String get profile_trails_empty_other_title;

  /// Text below 'No public trails yet' on another user's profile. {username} is that user's name.
  ///
  /// In en, this message translates to:
  /// **'Trails {username} makes public will appear here.'**
  String profile_trails_empty_other_body(String username);

  /// Heading on the user's own overview of lists when it is empty. A list is a collection of trails.
  ///
  /// In en, this message translates to:
  /// **'No lists yet'**
  String get profile_lists_empty_own_title;

  /// Text below 'No lists yet' on the user's own profile.
  ///
  /// In en, this message translates to:
  /// **'Lists group trails into collections, like a multi-day trek or your local favorites. Tap the plus button to create one.'**
  String get profile_lists_empty_own_body;

  /// Heading on another user's overview of lists when it is empty. A list is a collection of trails.
  ///
  /// In en, this message translates to:
  /// **'No public lists yet'**
  String get profile_lists_empty_other_title;

  /// Text below 'No public lists yet' on another user's profile. {username} is that user's name.
  ///
  /// In en, this message translates to:
  /// **'Lists {username} makes public will appear here.'**
  String profile_lists_empty_other_body(String username);

  /// Heading when a user does not follow anyone. Used for the user's own profile and for those of others, so avoid 'you'.
  ///
  /// In en, this message translates to:
  /// **'Not following anyone yet'**
  String get profile_following_empty_title;

  /// Text below 'Not following anyone yet' on the user's own profile. 'Instances' are other wanderer servers.
  ///
  /// In en, this message translates to:
  /// **'Follow people to stay up to date with their newest public trails, including people on other instances.'**
  String get profile_following_empty_own_body;

  /// Text below 'Not following anyone yet' on another user's profile. {username} is that user's name.
  ///
  /// In en, this message translates to:
  /// **'Accounts {username} follows will appear here.'**
  String profile_following_empty_other_body(String username);

  /// Heading when nobody follows a user. Used for the user's own profile and for those of others, so avoid 'you'.
  ///
  /// In en, this message translates to:
  /// **'No followers yet'**
  String get profile_followers_empty_title;

  /// Text below 'No followers yet' on the user's own profile.
  ///
  /// In en, this message translates to:
  /// **'People who follow you will appear here and stay up to date with your newest public trails.'**
  String get profile_followers_empty_own_body;

  /// Text below 'No followers yet' on another user's profile. {username} is that user's name.
  ///
  /// In en, this message translates to:
  /// **'People who follow {username} will appear here.'**
  String profile_followers_empty_other_body(String username);

  /// Heading in the library, the place for downloaded trails, when it is empty.
  ///
  /// In en, this message translates to:
  /// **'No downloaded trails'**
  String get library_empty_title;

  /// Text below 'No downloaded trails'.
  ///
  /// In en, this message translates to:
  /// **'Trails you download are kept here so you can open them offline.'**
  String get library_empty_body;

  /// Text below 'No trails found' in the library, the place for downloaded trails.
  ///
  /// In en, this message translates to:
  /// **'Try a different search term or clear your filters.'**
  String get library_empty_search_body;

  /// Search bar on the map and in the route planner that opens the search for a place. Verb.
  ///
  /// In en, this message translates to:
  /// **'Search location'**
  String get search_location;

  /// Shown when a search for wanderer servers has no results. {query} is the text the user typed.
  ///
  /// In en, this message translates to:
  /// **'No servers match \"{query}\"'**
  String no_servers_match_query(String query);

  /// Button when no server was found: uses the text the user typed as the server's web address. Verb.
  ///
  /// In en, this message translates to:
  /// **'Use custom URL instead'**
  String get use_custom_url_instead;

  /// Item in the three-dot menu of a trail (below 'Edit') and of the user's own summit log cards, shown once the elevation was replaced with terrain data. Resets the elevation gain and loss to the values computed from the heights recorded in the track file.
  ///
  /// In en, this message translates to:
  /// **'Reset elevation data'**
  String get reset_elevation_data;

  /// Title of the screen for choosing a wanderer server. 'Instance' means a server. Verb.
  ///
  /// In en, this message translates to:
  /// **'Select Instance'**
  String get select_instance;

  /// Hint in the field for the web address of a wanderer server. Keep the example 'wanderer.to'.
  ///
  /// In en, this message translates to:
  /// **'Enter server URL (e.g. wanderer.to)'**
  String get enter_server_url_hint;

  /// Heading above the wanderer servers the user has used before.
  ///
  /// In en, this message translates to:
  /// **'Last used'**
  String get last_used;

  /// Heading above the wanderer servers run by members of the community. 'Instances' means servers.
  ///
  /// In en, this message translates to:
  /// **'Community instances'**
  String get community_instances;

  /// List of wanderer servers: this server is for people from any country. Shown instead of 'For {countries}'.
  ///
  /// In en, this message translates to:
  /// **'For everyone'**
  String get server_for_everyone;

  /// List of wanderer servers: who a server is for. {countries} is one or more country names, separated by commas.
  ///
  /// In en, this message translates to:
  /// **'For {countries}'**
  String server_for_countries(String countries);

  /// List of wanderer servers: what most trails on a server are. {activities} is one or more activities, separated by commas, such as 'Hiking, Biking'.
  ///
  /// In en, this message translates to:
  /// **'Mostly {activities}'**
  String server_mostly(String activities);

  /// List of wanderer servers: label on a server where new accounts cannot be created.
  ///
  /// In en, this message translates to:
  /// **'Signup closed'**
  String get server_signup_closed;

  /// List of wanderer servers: label on a server that cannot be reached at the moment.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get server_offline;

  /// List of wanderer servers: note on the demo server, which is only for trying out wanderer.
  ///
  /// In en, this message translates to:
  /// **'For testing. Data is reset regularly.'**
  String get server_demo;

  /// List of wanderer servers: number of public trails on a server.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 public trail} other{{count} public trails}}'**
  String server_public_trails(int count);

  /// List of wanderer servers: number of users on a server.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 user} other{{count} users}}'**
  String server_users(int count);

  /// Link at the end of the list of wanderer servers. Opens a form for operators who want their server to be listed. Verb.
  ///
  /// In en, this message translates to:
  /// **'Add your server'**
  String get add_your_server;

  /// Hint in the search field of the library, the place for downloaded trails. Verb.
  ///
  /// In en, this message translates to:
  /// **'Search library…'**
  String get search_library;

  /// Settings: entry and title. {language} and {units} are filled with the translations of 'language' and 'units'. Usually only the '&' may need a change.
  ///
  /// In en, this message translates to:
  /// **'{language} & {units}'**
  String language_and_units(String language, String units);

  /// Trail form: button that opens the route of the trail in the route planner. Verb.
  ///
  /// In en, this message translates to:
  /// **'Edit route'**
  String get edit_route;

  /// Route planner: button that takes back the last change. Verb.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get undo;

  /// Route planner: button that repeats a change that was taken back. Verb.
  ///
  /// In en, this message translates to:
  /// **'Redo'**
  String get redo;

  /// Text editor: button for bold text.
  ///
  /// In en, this message translates to:
  /// **'Bold'**
  String get bold;

  /// Text editor: button for italic text.
  ///
  /// In en, this message translates to:
  /// **'Italic'**
  String get italic;

  /// Text editor: button for underlined text.
  ///
  /// In en, this message translates to:
  /// **'Underline'**
  String get underline;

  /// Text editor: button for a list with bullet points. Not a list of trails.
  ///
  /// In en, this message translates to:
  /// **'Bullet list'**
  String get bullet_list;

  /// Text editor: button that inserts the name of another user with @. Verb.
  ///
  /// In en, this message translates to:
  /// **'Mention someone'**
  String get mention_someone;

  /// Text editor: button for a numbered list. Not a list of trails.
  ///
  /// In en, this message translates to:
  /// **'Ordered list'**
  String get ordered_list;

  /// Text editor: button for a quoted, indented paragraph.
  ///
  /// In en, this message translates to:
  /// **'Blockquote'**
  String get blockquote;

  /// Library: tab with finished recordings that were not saved or uploaded yet. Keep it short. Use the same word as 'sync_draft'. {n} is how many there are.
  ///
  /// In en, this message translates to:
  /// **'Drafts ({n})'**
  String library_drafts(int n);

  /// Library: text below 'No trails found' when the search matches no draft.
  ///
  /// In en, this message translates to:
  /// **'Try a different search term.'**
  String get library_empty_drafts_search_body;

  /// Library: tab with the downloaded trails, next to the tab 'Drafts'. Adjective, the trails that were downloaded. Keep it short.
  ///
  /// In en, this message translates to:
  /// **'Downloaded'**
  String get library_downloads;

  /// Navigation tab with the trails downloaded to the device. Also a shortcut when long-pressing the app icon.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get library;

  /// Settings: entry for downloading maps of whole regions for use without internet.
  ///
  /// In en, this message translates to:
  /// **'Offline Maps/Regions'**
  String get settings_offline_regions_title;

  /// Offline maps: hint in the search field for regions. Verb.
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

  /// Offline maps: shown on a downloaded region when the server has newer map data.
  ///
  /// In en, this message translates to:
  /// **'Update available'**
  String get regions_update_available;

  /// Button that replaces a downloaded region or trail with the newest version. Verb.
  ///
  /// In en, this message translates to:
  /// **'Update'**
  String get regions_update_action;

  /// Offline maps: button that starts a failed download again. Verb.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get regions_retry;

  /// Offline maps: shown on a region whose map the server is still preparing.
  ///
  /// In en, this message translates to:
  /// **'Not yet available'**
  String get regions_not_yet_available;

  /// Offline maps: shown on a region whose map the server could not create. Not about the download.
  ///
  /// In en, this message translates to:
  /// **'Build failed'**
  String get regions_build_failed;

  /// Offline maps: title of the dialog before deleting a downloaded region. {name} is the name of the region.
  ///
  /// In en, this message translates to:
  /// **'Delete {name}?'**
  String regions_delete_confirm_title(String name);

  /// Offline maps: text of the dialog before deleting a downloaded region.
  ///
  /// In en, this message translates to:
  /// **'This removes the downloaded map and elevation data for this region. You\'ll need to download it again to use it offline.'**
  String get regions_delete_confirm_body;

  /// Offline maps: button that deletes the downloaded region. Verb.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get regions_delete_confirm_action;

  /// Offline maps: storage used on the device. {size} already contains the unit, {count} is the number of downloaded regions.
  ///
  /// In en, this message translates to:
  /// **'{size} used across {count} downloaded region(s)'**
  String regions_disk_usage_summary(String size, num count);

  /// Offline maps: heading when a search for regions has no results.
  ///
  /// In en, this message translates to:
  /// **'No matching regions'**
  String get regions_empty_search_title;

  /// Offline maps: text below 'No matching regions'.
  ///
  /// In en, this message translates to:
  /// **'Try a different search term.'**
  String get regions_empty_search_body;

  /// Offline maps: heading when the server offers no regions.
  ///
  /// In en, this message translates to:
  /// **'No offline regions available'**
  String get regions_empty_catalog_title;

  /// Offline maps: text below 'No offline regions available'. 'Instance' means the wanderer server.
  ///
  /// In en, this message translates to:
  /// **'Ask your Wanderer instance administrator to configure downloadable regions.'**
  String get regions_empty_catalog_body;

  /// Offline maps: the map itself (a vector map), as opposed to 'Elevation data', which is downloaded separately.
  ///
  /// In en, this message translates to:
  /// **'Vector'**
  String get regions_vector_tile_title;

  /// Offline maps: the heights of the terrain, downloaded separately from the map.
  ///
  /// In en, this message translates to:
  /// **'Elevation data'**
  String get regions_dem_tile_title;

  /// Offline maps: shown on a region that could not be downloaded.
  ///
  /// In en, this message translates to:
  /// **'Download failed'**
  String get regions_download_failed;

  /// Offline maps: shown at 'Elevation data', which can only be downloaded after the map of the same region.
  ///
  /// In en, this message translates to:
  /// **'Download map data first'**
  String get regions_dem_locked_subtitle;

  /// Offline maps: heading when the list of regions cannot be loaded without internet.
  ///
  /// In en, this message translates to:
  /// **'Can\'t load regions'**
  String get regions_offline_unavailable_title;

  /// Offline maps: text below 'Can't load regions'.
  ///
  /// In en, this message translates to:
  /// **'Connect to the internet to browse and manage downloadable regions.'**
  String get regions_offline_unavailable_body;

  /// Offline maps: error message when the border of a region cannot be drawn on the map.
  ///
  /// In en, this message translates to:
  /// **'Could not load region outline'**
  String get regions_map_geometry_failed;

  /// Offline maps: button that goes from the map back to the list of regions. Read out by screen readers.
  ///
  /// In en, this message translates to:
  /// **'Back to regions'**
  String get regions_map_back_label;

  /// Offline maps: read out by screen readers on a group of regions that can be opened. {name} is the name of the group, such as a country. Verb.
  ///
  /// In en, this message translates to:
  /// **'Expand {name}'**
  String regions_group_expand_label(String name);

  /// Offline maps: read out by screen readers on an open group of regions that can be closed. {name} is the name of the group, such as a country. Verb.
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

  /// Notice at the top of the settings screens while the device is offline.
  ///
  /// In en, this message translates to:
  /// **'You\'re offline. Settings are read-only until you reconnect.'**
  String get offline_settings_banner;

  /// Message when the user tries something that needs the internet while offline.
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

  /// Heading above the field for changing a comment. Verb.
  ///
  /// In en, this message translates to:
  /// **'Edit comment'**
  String get edit_comment;

  /// Verb. Button that publishes a new comment.
  ///
  /// In en, this message translates to:
  /// **'Post'**
  String get post_comment;

  /// Question before a comment is deleted.
  ///
  /// In en, this message translates to:
  /// **'Delete this comment? This can\'t be undone.'**
  String get delete_comment_confirm;

  /// Asked when leaving the comment editor with text that was not posted or saved. Answered with 'Discard' or 'Cancel'.
  ///
  /// In en, this message translates to:
  /// **'Discard your comment?'**
  String get discard_comment_confirm;

  /// Error message below the field for writing a comment.
  ///
  /// In en, this message translates to:
  /// **'Your comment could not be saved. Try again.'**
  String get error_saving_comment;

  /// Error message after a comment could not be deleted.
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

  /// Heading for creating a list, and title of the form. A list is a collection of trails.
  ///
  /// In en, this message translates to:
  /// **'New List'**
  String get new_list;

  /// Title of the form for an existing list, a collection of trails. Verb.
  ///
  /// In en, this message translates to:
  /// **'Edit List'**
  String get edit_list;

  /// Button that creates a list, a collection of trails. Verb.
  ///
  /// In en, this message translates to:
  /// **'Create list'**
  String get create_list;

  /// Explains what a list is, below 'Create list' and on the empty overview of lists.
  ///
  /// In en, this message translates to:
  /// **'Group trails into a collection, like a multi-day trek or your local favorites.'**
  String get create_list_description;

  /// List form: button for choosing a picture for the list. Verb.
  ///
  /// In en, this message translates to:
  /// **'Add image'**
  String get list_image_add;

  /// List form: button for choosing another picture for the list. Verb.
  ///
  /// In en, this message translates to:
  /// **'Change image'**
  String get list_image_change;

  /// List form: button that takes the picture off the list. Verb.
  ///
  /// In en, this message translates to:
  /// **'Remove image'**
  String get list_image_remove;

  /// List form: error message after choosing a picture.
  ///
  /// In en, this message translates to:
  /// **'This image is too large. Choose one below 5 MB.'**
  String get list_image_too_large;

  /// List form: button that opens the choice of trails, and title of that screen. Verb.
  ///
  /// In en, this message translates to:
  /// **'Add trails'**
  String get list_add_trails;

  /// List form: hint above the trails of the list.
  ///
  /// In en, this message translates to:
  /// **'Long-press and drag to reorder trails.'**
  String get list_reorder_trails_hint;

  /// Menu entry of a trail, and title of the screen for adding it to lists or taking it off them. Verb.
  ///
  /// In en, this message translates to:
  /// **'Manage lists'**
  String get manage_lists;

  /// Shown when the user wants to add a trail to a list but has none. A list is a collection of trails.
  ///
  /// In en, this message translates to:
  /// **'You have no lists yet'**
  String get no_own_lists;

  /// List form: shown while the list is empty.
  ///
  /// In en, this message translates to:
  /// **'This list has no trails yet.'**
  String get list_no_trails;

  /// Below the trails in the list editor, when others added private trails that are not shared with the user.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {This list also holds 1 trail you can\'t see. It stays in the list.} other {This list also holds {count} trails you can\'t see. They stay in the list.}}'**
  String list_hidden_trails(int count);

  /// Hint in the search field when adding trails to a list. Verb.
  ///
  /// In en, this message translates to:
  /// **'Search trails…'**
  String get search_trails;

  /// Heading above the trails offered for a list before the user types a search.
  ///
  /// In en, this message translates to:
  /// **'Your trails'**
  String get your_trails;

  /// List form: shown after choosing 'Public'. wanderer servers are connected, so public content is copied to other servers.
  ///
  /// In en, this message translates to:
  /// **'Public content is also sent to your followers on other servers. Setting it back to private does not remove those copies. Only deleting it does.'**
  String get public_federation_hint;

  /// List form: shown after changing a public list to 'Private'. wanderer servers are connected, so copies exist on other servers.
  ///
  /// In en, this message translates to:
  /// **'Copies already sent to other servers stay there. Only deleting removes them.'**
  String get private_federation_hint;

  /// Asked when saving a public list. Answered with 'Cancel', 'Keep private' or 'Make public'.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {This list is public, but 1 of your trails in it is private. Others won\'t see that trail unless you make it public too.} other {This list is public, but {count} of your trails in it are private. Others won\'t see those trails unless you make them public too.}}'**
  String list_private_trails_confirm(int count);

  /// Button when making a list public that contains private trails: leaves these trails private. Verb.
  ///
  /// In en, this message translates to:
  /// **'Keep private'**
  String get keep_private;

  /// Button when making a list public that contains private trails: makes these trails public too. Verb.
  ///
  /// In en, this message translates to:
  /// **'Make public'**
  String get make_public;

  /// Short message after a list was saved.
  ///
  /// In en, this message translates to:
  /// **'List saved successfully'**
  String get list_saved_successfully;

  /// Error message when a list could not be saved.
  ///
  /// In en, this message translates to:
  /// **'Error saving list'**
  String get error_saving_list;

  /// Error message when a list could not be loaded for editing.
  ///
  /// In en, this message translates to:
  /// **'The list could not be loaded.'**
  String get error_loading_list;

  /// Error message when a list could not be deleted.
  ///
  /// In en, this message translates to:
  /// **'Error deleting list'**
  String get error_deleting_list;

  /// Question before a list is deleted.
  ///
  /// In en, this message translates to:
  /// **'Do you really want to delete this list? The trails in the list will still be available.'**
  String get delete_list_confirm;

  /// Question when leaving the list form with unsaved changes. Buttons: 'Cancel' and 'Discard'.
  ///
  /// In en, this message translates to:
  /// **'Discard your changes to this list?'**
  String get discard_list_confirm;

  /// Shown when the list of notifications is empty.
  ///
  /// In en, this message translates to:
  /// **'No notifications'**
  String get no_notifications;

  /// Button above the list of notifications. Verb.
  ///
  /// In en, this message translates to:
  /// **'Mark all as read'**
  String get mark_all_as_read;

  /// Read out by screen readers on a notification that is new. Adjective.
  ///
  /// In en, this message translates to:
  /// **'Unread'**
  String get notification_unread;

  /// Error message after 'Mark all as read'.
  ///
  /// In en, this message translates to:
  /// **'Not all notifications could be marked as read.'**
  String get error_marking_notifications;

  /// Shown in place of the notifications while the device is offline.
  ///
  /// In en, this message translates to:
  /// **'Your notifications will show up here once you are back online.'**
  String get offline_notifications_body;

  /// Notification. {user} is the name of the person who shared the trail.
  ///
  /// In en, this message translates to:
  /// **'{user} shared a trail with you'**
  String notification_trail_share(String user);

  /// Notification. {user} is the name of the person who shared the list, a collection of trails.
  ///
  /// In en, this message translates to:
  /// **'{user} shared a list with you'**
  String notification_list_share(String user);

  /// Notification. The name of the follower is not part of the text.
  ///
  /// In en, this message translates to:
  /// **'You have a new follower'**
  String get notification_new_follower;

  /// Notification. {user} is the name of the person who commented, {trail} the name of the trail.
  ///
  /// In en, this message translates to:
  /// **'{user} left a comment on your trail \"{trail}\"'**
  String notification_trail_comment(String user, String trail);

  /// Notification. {user} is the name of the person who liked the trail, {trail} the name of the trail.
  ///
  /// In en, this message translates to:
  /// **'{user} liked your trail \"{trail}\"'**
  String notification_trail_like(String user, String trail);

  /// Notification. A summit log is an entry in a trail's summit book. {user} is the name of the person who wrote it, {trail} the name of the trail.
  ///
  /// In en, this message translates to:
  /// **'{user} created a summit log on your trail \"{trail}\"'**
  String notification_summit_log_create(String user, String trail);

  /// Notification. {user} is the name of the person who wrote the user's name with @ in a comment.
  ///
  /// In en, this message translates to:
  /// **'{user} mentioned you in a comment'**
  String notification_comment_mention(String user);

  /// Notification. {user} is the name of the person who wrote the user's name with @ in the description of a trail.
  ///
  /// In en, this message translates to:
  /// **'{user} mentioned you in a trail'**
  String notification_trail_mention(String user);

  /// Notification. {user} is the name of the person who wrote the user's name with @ in a summit book entry.
  ///
  /// In en, this message translates to:
  /// **'{user} mentioned you in a summit log'**
  String notification_summit_log_mention(String user);

  /// Notification of a kind this version of the app does not know. {user} is the name of the person who caused it.
  ///
  /// In en, this message translates to:
  /// **'New notification from {user}'**
  String notification_unknown(String user);

  /// Title of the screen for sharing a trail. Verb.
  ///
  /// In en, this message translates to:
  /// **'Share trail'**
  String get share_trail;

  /// Title of the screen for sharing a list, a collection of trails. Verb.
  ///
  /// In en, this message translates to:
  /// **'Share list'**
  String get share_list;

  /// Share screen: hint in the search field for people. '@user@server' shows how to write the address of somebody on another server; 'user' and 'server' may be translated, the @ signs stay.
  ///
  /// In en, this message translates to:
  /// **'Name or @user@server'**
  String get share_search_hint;

  /// Share screen: shown when the search for people has no results. 'Else' because people who already have access are left out.
  ///
  /// In en, this message translates to:
  /// **'Nobody else found'**
  String get share_nobody_found;

  /// Share screen: heading above the people who have access. Also read out on the share symbol of a trail or list.
  ///
  /// In en, this message translates to:
  /// **'Shared with'**
  String get shared_with;

  /// Share screen: shown below 'Shared with' when nobody has access.
  ///
  /// In en, this message translates to:
  /// **'Not shared with anyone'**
  String get not_shared;

  /// Share screen: permission of a person, chosen next to their name. The opposite is 'Can edit'.
  ///
  /// In en, this message translates to:
  /// **'Can view'**
  String get can_view;

  /// Share screen: permission of a person, chosen next to their name. Includes viewing.
  ///
  /// In en, this message translates to:
  /// **'Can edit'**
  String get can_edit;

  /// Share screen: note below the people with access when one of them uses another wanderer server.
  ///
  /// In en, this message translates to:
  /// **'People on other servers can only view.'**
  String get share_remote_view_only;

  /// Share screen: message when choosing a person on another wanderer server for a private trail.
  ///
  /// In en, this message translates to:
  /// **'A trail must be public to be shared with people on other servers.'**
  String get share_trail_must_be_public;

  /// Share screen: message when choosing a person on another wanderer server for a private list.
  ///
  /// In en, this message translates to:
  /// **'A list must be public to be shared with people on other servers.'**
  String get share_list_must_be_public;

  /// Share screen: explains what sharing a list means for the trails in it.
  ///
  /// In en, this message translates to:
  /// **'Sharing a list also shares your private trails in it with people on your server. People on other servers only see public trails.'**
  String get share_list_info;

  /// Share screen: question before taking away a person's access. {user} is the name of the person.
  ///
  /// In en, this message translates to:
  /// **'Stop sharing with {user}?'**
  String stop_sharing_confirm(String user);

  /// Share screen: note below the question 'Stop sharing with …?' for a list.
  ///
  /// In en, this message translates to:
  /// **'Trails that were shared along with the list stay shared.'**
  String get stop_sharing_list_note;

  /// Share screen: heading above the settings for who can open the link.
  ///
  /// In en, this message translates to:
  /// **'Public access'**
  String get public_access;

  /// Share screen: option for the link. Access is limited to certain people, as opposed to 'Everyone with the link'.
  ///
  /// In en, this message translates to:
  /// **'Limited'**
  String get link_access_limited;

  /// Share screen: explains the option 'Limited'.
  ///
  /// In en, this message translates to:
  /// **'Only people with access can open the link'**
  String get link_access_limited_description;

  /// Share screen: option for the link. Everyone who has the link gets access, as opposed to 'Limited'.
  ///
  /// In en, this message translates to:
  /// **'Everyone with the link'**
  String get link_access_everyone;

  /// Share screen: explains the option 'Everyone with the link'.
  ///
  /// In en, this message translates to:
  /// **'Anyone on the internet who has the link can see this trail'**
  String get link_access_everyone_description;

  /// Share screen: shown below 'Public access' for a public trail or list. 'This' stands for either of them.
  ///
  /// In en, this message translates to:
  /// **'This is public: everyone can open the link.'**
  String get share_public_hint;

  /// Share screen: shown below 'Public access' for a private list.
  ///
  /// In en, this message translates to:
  /// **'Only people with access can open the link.'**
  String get share_list_private_hint;

  /// Short message after 'Copy Link'.
  ///
  /// In en, this message translates to:
  /// **'Link copied'**
  String get link_copied;

  /// Share screen: error message after changing who has access.
  ///
  /// In en, this message translates to:
  /// **'The change could not be saved.'**
  String get error_sharing;

  /// Share screen: shown in place of the people with access when they could not be loaded.
  ///
  /// In en, this message translates to:
  /// **'Could not load who this is shared with.'**
  String get error_loading_shares;

  /// Share screen: error message after sharing a list that contains private trails.
  ///
  /// In en, this message translates to:
  /// **'The list is shared, but not all of your private trails in it.'**
  String get error_sharing_list_trails;

  /// Asked when adding private trails to a shared list. {names} is one or more names. Answered with 'Don't share' or 'Share'.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {{names} can open this list, but not the private trail you are adding. Share the trail as well?} other {{names} can open this list, but not the {count} private trails you are adding. Share the trails as well?}}'**
  String share_new_trails_confirm(int count, String names);

  /// Button when a private trail is added to a shared list: people with access to the list do not get access to the trail. Verb.
  ///
  /// In en, this message translates to:
  /// **'Don\'t share'**
  String get dont_share;

  /// Error message when a trail was added to a shared list but the people with access to the list did not get access to the trail.
  ///
  /// In en, this message translates to:
  /// **'The list was saved, but the trails could not be shared.'**
  String get error_sharing_trails;

  /// Shown when tapping the share symbol of a trail or list the user may only view. {user} is the name of the owner.
  ///
  /// In en, this message translates to:
  /// **'Shared by {user}. You can view it.'**
  String shared_by_view(String user);

  /// Shown when tapping the share symbol of a trail or list the user may change. {user} is the name of the owner.
  ///
  /// In en, this message translates to:
  /// **'Shared by {user}. You can edit it.'**
  String shared_by_edit(String user);

  /// Menu entry of a trail that saves it as a file. Verb.
  ///
  /// In en, this message translates to:
  /// **'Export'**
  String get export;

  /// Title of the panel for saving a trail as a file. Verb.
  ///
  /// In en, this message translates to:
  /// **'Export trail'**
  String get export_trail;

  /// Export: label of the choice of the file format, such as GPX.
  ///
  /// In en, this message translates to:
  /// **'File format'**
  String get export_format;

  /// Export: heading above what else to put into the file, such as photos and the summit book. Verb.
  ///
  /// In en, this message translates to:
  /// **'Include'**
  String get export_include;

  /// Export: text below 'Include'.
  ///
  /// In en, this message translates to:
  /// **'With photos or the summit book you get a ZIP file.'**
  String get export_zip_hint;

  /// Export: shown at a part that is not available while the device is offline. 'Connection' means internet.
  ///
  /// In en, this message translates to:
  /// **'Needs a connection'**
  String get needs_connection;

  /// Short message after the exported file was saved.
  ///
  /// In en, this message translates to:
  /// **'Trail exported'**
  String get export_saved;

  /// Export: error message.
  ///
  /// In en, this message translates to:
  /// **'The trail could not be exported.'**
  String get error_exporting_trail;

  /// Export: button that selects all photos. Verb.
  ///
  /// In en, this message translates to:
  /// **'Select all'**
  String get select_all;

  /// Export: button that takes all photos out of the selection. Verb.
  ///
  /// In en, this message translates to:
  /// **'Deselect all'**
  String get deselect_all;

  /// Export: number of photos selected, such as '3 of 12 selected'. {selected} and {total} are numbers.
  ///
  /// In en, this message translates to:
  /// **'{selected} of {total} selected'**
  String selected_of_total(int selected, int total);

  /// Button during navigation or a recording that opens the camera. The photo becomes a waypoint. Verb.
  ///
  /// In en, this message translates to:
  /// **'Take a photo'**
  String get take_photo;

  /// Error message after taking a photo during navigation or a recording.
  ///
  /// In en, this message translates to:
  /// **'The photo could not be added.'**
  String get photo_waypoint_failed;

  /// Error message after 'Take a photo'. 'Settings' means the phone's system settings.
  ///
  /// In en, this message translates to:
  /// **'The camera could not be opened. Check the camera permission in the settings.'**
  String get camera_unavailable;

  /// Warning in the dialog shown when leaving navigation or a recording. {count} is the number of photos taken on the way.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {Exiting without saving deletes the photo you took.} other {Exiting without saving deletes the {count} photos you took.}}'**
  String exit_deletes_photos(int count);

  /// Settings: entry and title of the screen for alerts while navigating.
  ///
  /// In en, this message translates to:
  /// **'Navigation'**
  String get navigation;

  /// Title of the notification when the user is too far from the trail during navigation.
  ///
  /// In en, this message translates to:
  /// **'You\'ve left the trail'**
  String get off_route_title;

  /// Text of the notification 'You've left the trail'. {distance} already contains the unit.
  ///
  /// In en, this message translates to:
  /// **'The trail is {distance} away'**
  String off_route_distance(String distance);

  /// Navigation settings: switch for a message when leaving the trail. Also the name of this kind of notification in the system settings.
  ///
  /// In en, this message translates to:
  /// **'Off-route alert'**
  String get off_route_alert;

  /// Navigation settings: text below 'Off-route alert'.
  ///
  /// In en, this message translates to:
  /// **'Vibrates and shows a message when you leave the trail while navigating.'**
  String get off_route_alert_description;

  /// Navigation settings: switch for a message at the end of the trail. Also the name of this kind of notification in the system settings.
  ///
  /// In en, this message translates to:
  /// **'Arrival alert'**
  String get arrival_alert;

  /// Navigation settings: text below 'Arrival alert'.
  ///
  /// In en, this message translates to:
  /// **'Vibrates and shows a message when you reach the end of the trail while navigating.'**
  String get arrival_alert_description;

  /// Label above the distance left to the end of the trail, on the navigation screen. Keep it short: a third of the screen's width.
  ///
  /// In en, this message translates to:
  /// **'To the end'**
  String get distance_to_end;

  /// This and the other maneuver_ texts are directions shown on the navigation screen, in notifications and spoken aloud, on foot and by bike, for example 'Turn right'. Short, without a full stop. They are used whenever the server's instruction, which also names the street, is in another language than the app's, for English users too. Leave a text out rather than copying the English one.
  ///
  /// In en, this message translates to:
  /// **'Follow the trail'**
  String get maneuver_start;

  /// Turn instruction during navigation.
  ///
  /// In en, this message translates to:
  /// **'Continue straight ahead'**
  String get maneuver_straight;

  /// Turn instruction during navigation: a gentle turn, less than 'Turn right'.
  ///
  /// In en, this message translates to:
  /// **'Turn slightly right'**
  String get maneuver_slight_right;

  /// Turn instruction during navigation.
  ///
  /// In en, this message translates to:
  /// **'Turn right'**
  String get maneuver_right;

  /// Turn instruction during navigation: a tight turn, more than 'Turn right'.
  ///
  /// In en, this message translates to:
  /// **'Turn sharp right'**
  String get maneuver_sharp_right;

  /// Turn instruction during navigation: go back the way you came.
  ///
  /// In en, this message translates to:
  /// **'Turn around'**
  String get maneuver_u_turn;

  /// Turn instruction during navigation: a tight turn, more than 'Turn left'.
  ///
  /// In en, this message translates to:
  /// **'Turn sharp left'**
  String get maneuver_sharp_left;

  /// Turn instruction during navigation.
  ///
  /// In en, this message translates to:
  /// **'Turn left'**
  String get maneuver_left;

  /// Turn instruction during navigation: a gentle turn, less than 'Turn left'.
  ///
  /// In en, this message translates to:
  /// **'Turn slightly left'**
  String get maneuver_slight_left;

  /// Turn instruction during navigation. A ramp is a road that leads up or down to another road.
  ///
  /// In en, this message translates to:
  /// **'Take the ramp on the right'**
  String get maneuver_ramp_right;

  /// Turn instruction during navigation. A ramp is a road that leads up or down to another road.
  ///
  /// In en, this message translates to:
  /// **'Take the ramp on the left'**
  String get maneuver_ramp_left;

  /// Turn instruction during navigation: leave the road by the exit. Not the exit of a building.
  ///
  /// In en, this message translates to:
  /// **'Take the exit on the right'**
  String get maneuver_exit_right;

  /// Turn instruction during navigation: leave the road by the exit. Not the exit of a building.
  ///
  /// In en, this message translates to:
  /// **'Take the exit on the left'**
  String get maneuver_exit_left;

  /// Turn instruction during navigation: stay on the right where the way forks.
  ///
  /// In en, this message translates to:
  /// **'Keep right'**
  String get maneuver_keep_right;

  /// Turn instruction during navigation: stay on the left where the way forks.
  ///
  /// In en, this message translates to:
  /// **'Keep left'**
  String get maneuver_keep_left;

  /// Turn instruction during navigation.
  ///
  /// In en, this message translates to:
  /// **'Enter the roundabout'**
  String get maneuver_enter_roundabout;

  /// Turn instruction during navigation.
  ///
  /// In en, this message translates to:
  /// **'Leave the roundabout'**
  String get maneuver_exit_roundabout;

  /// Turn instruction during navigation: board a ferry.
  ///
  /// In en, this message translates to:
  /// **'Take the ferry'**
  String get maneuver_ferry;

  /// Turn instruction during navigation: get off the ferry.
  ///
  /// In en, this message translates to:
  /// **'Leave the ferry'**
  String get maneuver_leave_ferry;

  /// Turn instruction during navigation: join another road on the right.
  ///
  /// In en, this message translates to:
  /// **'Merge right'**
  String get maneuver_merge_right;

  /// Turn instruction during navigation: join another road on the left.
  ///
  /// In en, this message translates to:
  /// **'Merge left'**
  String get maneuver_merge_left;

  /// Navigation settings: switch for messages before a turn. Also the name of this kind of notification in the system settings. A cue is a short hint on where to turn.
  ///
  /// In en, this message translates to:
  /// **'Turn cues'**
  String get turn_cues;

  /// Navigation settings: text below 'Turn cues'.
  ///
  /// In en, this message translates to:
  /// **'Vibrates and shows a message shortly before a turn while navigating.'**
  String get turn_cues_description;

  /// Second line of a turn notification, for the turn that follows: 'Then, after 45 m: Turn left.'
  ///
  /// In en, this message translates to:
  /// **'Then, after {distance}: {instruction}'**
  String turn_cue_then(String distance, String instruction);

  /// Read aloud while navigating, for example 'In 90 metres: Turn right'. The number is a multiple of 10. Write units out, they are spoken. Leave a text out rather than copying the English one.
  ///
  /// In en, this message translates to:
  /// **'In {count} metres: {instruction}'**
  String spoken_turn_meters(int count, String instruction);

  /// As spoken_turn_meters, with imperial units.
  ///
  /// In en, this message translates to:
  /// **'In {count} feet: {instruction}'**
  String spoken_turn_feet(int count, String instruction);

  /// Read aloud after spoken_turn_meters when a second turn follows closely: 'Then, after 20 metres: Turn left'. Write units out. Leave a text out rather than copying the English one.
  ///
  /// In en, this message translates to:
  /// **'Then, after {count} metres: {instruction}'**
  String spoken_then_meters(int count, String instruction);

  /// As spoken_then_meters, with imperial units.
  ///
  /// In en, this message translates to:
  /// **'Then, after {count} feet: {instruction}'**
  String spoken_then_feet(int count, String instruction);

  /// Navigation settings: switch for reading the turn instructions aloud.
  ///
  /// In en, this message translates to:
  /// **'Spoken instructions'**
  String get spoken_instructions;

  /// Navigation settings: explanation below the 'Spoken instructions' switch. 'Other audio' is music or a podcast from another app.
  ///
  /// In en, this message translates to:
  /// **'Says each turn aloud while navigating, and tells you when you leave the trail. Other audio gets quieter meanwhile.'**
  String get spoken_instructions_description;

  /// Short message after switching on spoken instructions when the phone has no text-to-speech voice for the language that works offline.
  ///
  /// In en, this message translates to:
  /// **'Your phone has no offline voice for the instructions. It vibrates or shows a message instead.'**
  String get spoken_instructions_no_voice;

  /// Button on the navigation screen that silences the spoken instructions for this navigation only. Read by screen readers.
  ///
  /// In en, this message translates to:
  /// **'Mute the voice'**
  String get mute_voice;

  /// Button on the navigation screen that turns the silenced spoken instructions back on. Read by screen readers.
  ///
  /// In en, this message translates to:
  /// **'Unmute the voice'**
  String get unmute_voice;

  /// Button on the user's own profile, and title of the screen it opens: a look back at the user's own activities, with totals and a list.
  ///
  /// In en, this message translates to:
  /// **'Statistics'**
  String get statistics;

  /// Statistics: label below the number of activities. An activity is a hike, bike ride and so on, not only a hike.
  ///
  /// In en, this message translates to:
  /// **'Activities'**
  String get statistics_activities;

  /// Statistics: number of activities in a month, next to the month's name.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1 {1 activity} other {{n} activities}}'**
  String statistics_activity_count(num n);

  /// Statistics: choice in the category filter that shows the activities of every category.
  ///
  /// In en, this message translates to:
  /// **'All categories'**
  String get statistics_all_categories;

  /// Statistics: choice in the year filter that shows the activities of every year.
  ///
  /// In en, this message translates to:
  /// **'All time'**
  String get statistics_all_time;

  /// Statistics: title of the sheet with the years to choose from.
  ///
  /// In en, this message translates to:
  /// **'Period'**
  String get statistics_period;

  /// Statistics: title when the user has no activities at all.
  ///
  /// In en, this message translates to:
  /// **'Nothing counted yet'**
  String get statistics_empty_title;

  /// Statistics: explanation when the user has no activities. 'Completed' is the setting in the trail editor. A summit log is a dated entry about having done a trail.
  ///
  /// In en, this message translates to:
  /// **'An activity counts once you mark its trail as completed or add a summit log. Recorded trails count on the day of the recording.'**
  String get statistics_empty_body;

  /// Statistics: button that opens the user's own trails, filtered to those not marked as completed.
  ///
  /// In en, this message translates to:
  /// **'Trails not completed'**
  String get statistics_empty_action;

  /// Statistics: title when the chosen year and category have no activities, but others do.
  ///
  /// In en, this message translates to:
  /// **'No activities here'**
  String get statistics_no_match_title;

  /// Statistics: text below 'No activities here'.
  ///
  /// In en, this message translates to:
  /// **'Try another year or category.'**
  String get statistics_no_match_body;

  /// Statistics: button that removes the category filter when it leaves no activities.
  ///
  /// In en, this message translates to:
  /// **'Show all categories'**
  String get statistics_show_all_categories;

  /// Statistics: shown instead of the trail's name when the user can no longer see the trail of an activity.
  ///
  /// In en, this message translates to:
  /// **'Trail not available'**
  String get statistics_trail_unavailable;

  /// Statistics: text of the offline state, below 'You're offline'.
  ///
  /// In en, this message translates to:
  /// **'Connect to the internet to see your statistics.'**
  String get offline_statistics_body;

  /// Statistics: button on the map that zooms out until every route is in view. Read by screen readers.
  ///
  /// In en, this message translates to:
  /// **'Show all routes'**
  String get statistics_show_all_routes;

  /// Statistics: number of activities that are counted but not on the map, because their trail has no route.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1 {1 activity without a route} other {{n} activities without a route}}'**
  String statistics_without_route(num n);

  /// Statistics: heading of a chart with one bar per month.
  ///
  /// In en, this message translates to:
  /// **'By month'**
  String get statistics_by_month;

  /// Statistics: heading of a chart with one bar per year.
  ///
  /// In en, this message translates to:
  /// **'By year'**
  String get statistics_by_year;

  /// Statistics: heading of a chart with one bar per category, such as hiking or biking.
  ///
  /// In en, this message translates to:
  /// **'By category'**
  String get statistics_by_category;

  /// Statistics: name for activities whose trail has no category, or is not available.
  ///
  /// In en, this message translates to:
  /// **'No category'**
  String get statistics_no_category;

  /// Read aloud when navigation starts, so that the user knows the voice works. Short and encouraging. Leave it out rather than copying the English one.
  ///
  /// In en, this message translates to:
  /// **'Let\'s go'**
  String get spoken_start;

  /// Read aloud when the user reaches the end of the trail while navigating. Short. Leave it out rather than copying the English one.
  ///
  /// In en, this message translates to:
  /// **'Trail completed'**
  String get spoken_arrival;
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
