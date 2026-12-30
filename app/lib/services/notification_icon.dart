/// The Android icon of every notification the app shows, a drawable.
///
/// Android looks it up by name while the app runs, so nothing in the build
/// refers to it: `res/raw/keep.xml` has to list it, or a release build leaves it
/// out. The notifications plugin then refuses to show anything at all.
const androidNotificationIcon = 'ic_notification_icon';
