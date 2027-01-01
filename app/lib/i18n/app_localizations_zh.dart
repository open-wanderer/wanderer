// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get about => '关于';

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
  String get account_delete_confirm => '您现在要删除当前账户，所有的路线都会删除无法恢复，确认继续操作吗？';

  @override
  String get account_privacy => '账户隐私';

  @override
  String get add_bio => '添加个人信息';

  @override
  String get bio_saved_successfully => 'Bio saved successfully';

  @override
  String get add_waypoint => '添加坐标';

  @override
  String get after => '之后';

  @override
  String get all => 'All';

  @override
  String get altitude => '海拔';

  @override
  String get author => '作者';

  @override
  String get average_speed => '平均速度';

  @override
  String get background_location_body =>
      'wanderer 会在后台收集位置数据，以便在屏幕关闭或应用关闭时继续记录您的路线。在您选择保存路线之前，记录的轨迹会一直保留在您的设备上。\n\nAndroid 仅在系统设置中提供此选项：打开“权限”→“位置信息”，然后选择“始终允许”。';

  @override
  String get background_location_confirm => 'Open settings';

  @override
  String get background_location_title => 'Keep recording in the background';

  @override
  String get basic_info => '基本信息';

  @override
  String get before => '之前';

  @override
  String get by => '由';

  @override
  String get cancel => '取消';

  @override
  String get discard => 'Discard';

  @override
  String get discard_trail_confirm => 'Discard this trail and its changes?';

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
      other: '卡片',
      one: '卡片',
    );
    return '$_temp0';
  }

  @override
  String get categories => '分类';

  @override
  String get category => '分类';

  @override
  String get change_email => '更改邮箱';

  @override
  String get change_password => '更改密码';

  @override
  String get clear_all => '清除全部';

  @override
  String get close => '关闭';

  @override
  String comment(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '评论',
      one: '评论',
    );
    return '$_temp0';
  }

  @override
  String get completed => '已完成';

  @override
  String get completion_status => '完成状态';

  @override
  String get confirm_deletion => '确认删除';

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
  String get copy_link => '复制链接';

  @override
  String get create_waypoint => '创建路径点';

  @override
  String get creation_date => '创建日期';

  @override
  String get current_password => '当前密码';

  @override
  String get danger_zone => '危险区域';

  @override
  String get date => '日期';

  @override
  String get delete => '删除';

  @override
  String get not_now => 'Not now';

  @override
  String get open => 'Open';

  @override
  String get delete_account => '注销账户';

  @override
  String get delete_trail_confirm => '您确认想要删除当前行程？此操作不可撤回。';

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
  String get description => '描述';

  @override
  String get difficult => '困难';

  @override
  String get difficulty => '难度';

  @override
  String get directions => '导航';

  @override
  String get distance => '距离';

  @override
  String get download => '下载';

  @override
  String get duration => '持续时间';

  @override
  String get easy => '简单';

  @override
  String get edit => '编辑';

  @override
  String get edit_needs_connection =>
      'Editing works on the server copy of this trail. Connect to the internet to edit it.';

  @override
  String get edit_waypoint => '编辑坐标';

  @override
  String get edited => '已编辑';

  @override
  String get elevation_gain => '上升海拔';

  @override
  String get elevation_loss => '下降海拔';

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
  String get email => '电子邮箱';

  @override
  String get email_not_unique => '此电子邮件地址已被使用。';

  @override
  String get email_updated => '邮箱已更改';

  @override
  String get error_deleting_trail => 'Error deleting trail';

  @override
  String get error_reading_file => '读取文件错误';

  @override
  String get error_saving_settings => 'Error saving settings';

  @override
  String get error_saving_trail => '保存路线失败';

  @override
  String get error_updating_password => '更新密码失败';

  @override
  String get explore => '探索';

  @override
  String get exit_navigation => 'Exit';

  @override
  String get stop_navigation_confirm =>
      'Stop navigation and return to the trail?';

  @override
  String get stop_recording => '停止录制';

  @override
  String get stop_recording_confirm => '停止录制？';

  @override
  String get search_this_area => 'Search this area';

  @override
  String get filter_category_deselect_hint =>
      'Press and hold to deselect a category';

  @override
  String get filter_tags => '过滤标签';

  @override
  String get filter_trails => 'Filter trails';

  @override
  String get finish => '完成';

  @override
  String get finish_disabled_hint =>
      'Add at least 2 anchors to finish your route.';

  @override
  String get follow => '关注';

  @override
  String get followers => '关注者';

  @override
  String get following => '已关注';

  @override
  String get from_photos => '来自照片';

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
  String get help => '帮助';

  @override
  String get hiking => '徒步';

  @override
  String get home => '主页';

  @override
  String get icon => '图标';

  @override
  String get imperial => '英制';

  @override
  String get joined => '已加入';

  @override
  String get language => '语言';

  @override
  String get latitude => '纬度';

  @override
  String get like_status => '喜欢状态';

  @override
  String get liked => '赞';

  @override
  String get likes => '赞';

  @override
  String list(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '列表',
      one: '列表',
    );
    return '$_temp0';
  }

  @override
  String get location => '地点';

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
  String get login => '登录';

  @override
  String get logout => '登出';

  @override
  String get longitude => '经度';

  @override
  String get map => '地图';

  @override
  String get metric => '公制';

  @override
  String get moderate => '中等';

  @override
  String get my_account => '我的账户';

  @override
  String in_distance(String distance) {
    return 'in $distance';
  }

  @override
  String get name => '名称';

  @override
  String get navigate => 'Navigate';

  @override
  String get new_password => '新密码';

  @override
  String get new_password_success => '新密码已设置';

  @override
  String get new_trail => '创建新路线';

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
  String get no_comments_so_far => '到目前为止没有评论';

  @override
  String get no_data => '无数据';

  @override
  String get no_description_for_now => '暂无描述';

  @override
  String get no_difficulty => 'Not specified';

  @override
  String get no_gps_data_in_image => '图像中没有GPS数据';

  @override
  String get no_preference => '尚未规划';

  @override
  String get no_trails_found => 'No trails found';

  @override
  String get not_completed => '未完成';

  @override
  String get notifications => '通知';

  @override
  String get only_me => '仅自己';

  @override
  String get or => '或';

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
  String get password => '密码';

  @override
  String get password_confirm => '确认密码';

  @override
  String get passwords_must_match => '两次输入的密码必须一致';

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
  String get photos => '图片';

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
  String get privacy => '隐私';

  @override
  String get private => '非公开的';

  @override
  String get profile => '个人资料';

  @override
  String get public => '公开';

  @override
  String get reached_end_of_trail => 'You\'ve reached the end of the trail.';

  @override
  String get register => '注册';

  @override
  String get reorder_photos_hint => 'Long-press and drag to reorder photos.';

  @override
  String get reset => '重置';

  @override
  String get resume => 'Resume';

  @override
  String resume_navigation_prompt(String trail) {
    return 'Resume navigation on $trail?';
  }

  @override
  String get resume_recording_prompt => '恢复录制？';

  @override
  String route(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Routes',
      one: 'Route',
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
  String get save => '保存';

  @override
  String get save_track => 'Save track';

  @override
  String get search => 'Search';

  @override
  String get search_for_trails_places => '搜索路线、地点';

  @override
  String get select_date => 'Select date';

  @override
  String get settings => '设置';

  @override
  String get settings_notification_comment_mention => '有人在评论中提到您';

  @override
  String get settings_notification_list_share => '有人与您分享了一个列表';

  @override
  String get settings_notification_new_follower => '您有一位新关注者';

  @override
  String get settings_notification_summit_log_create => '有人在您的轨迹上创建了一个summit日志';

  @override
  String get settings_notification_summit_log_mention => '有人在summit日志中提到了你';

  @override
  String get settings_notification_trail_comment => '有人在你的轨迹上留下了一条评论';

  @override
  String get settings_notification_trail_like => '有人赞了你的轨迹';

  @override
  String get settings_notification_trail_mention => '有人在轨迹中提到你';

  @override
  String get settings_notification_trail_share => '有人与您分享了一条轨迹';

  @override
  String get settings_privacy_account_private =>
      '只有您可以看到您的个人资料。您将不会出现在搜索结果中。 其他用户不能关注您或与您分享轨迹。您仍然可以发布轨迹或列表。';

  @override
  String get settings_privacy_account_public =>
      '每个人都可以看到您的个人资料。您将出现在搜索结果中。其他用户可以关注您并与您分享轨迹。';

  @override
  String get settings_privacy_lists_private =>
      '您的列表默认是私密的。只有您能够看到它们。 您可以在任何时候修改此设置。';

  @override
  String get settings_privacy_lists_public =>
      '您的列表默认是公开的。每个人都可以看到它们。您可以在任何时候更改此设置为个人列表使用。';

  @override
  String get settings_privacy_trails_private =>
      '您的轨迹默认是私密的。只有您能够看到它们。 您可以在任何时候修改此设置。';

  @override
  String get settings_privacy_trails_public =>
      '您的轨迹默认是公开的。每个人都可以看到它们。您可以在任何时候更改此设置为个人轨迹。';

  @override
  String get share => '分享';

  @override
  String get share_profile => '分享个人资料';

  @override
  String get shared => '共享';

  @override
  String get shortcut_new_trail => 'New trail';

  @override
  String get show_on_map => '地图中展示';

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
  String get slogan => '你的路线。你的数据。你的服务器。';

  @override
  String get sort => '排序';

  @override
  String get speed => '速度';

  @override
  String get start => '开始';

  @override
  String get subcategories => '子分类';

  @override
  String get summit_book => '详细日程';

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
  String get tags => '标签';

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
      other: '路线',
      one: '路线',
    );
    return '$_temp0';
  }

  @override
  String get trail_saved_successfully => '路线保存成功';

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
  String get units => '单位';

  @override
  String get update_elevation_with_terrain_data =>
      'Update elevation with terrain data';

  @override
  String get users => 'Users';

  @override
  String get username => '用户名';

  @override
  String get username_not_unique => '此用户名已被使用。请尝试其他用户名。';

  @override
  String get visibilty_status => '可见状态';

  @override
  String get web => 'App and web';

  @override
  String waypoints(num n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '路点',
      one: '路点',
    );
    return '$_temp0';
  }

  @override
  String get welcome_to => 'Welcome to';

  @override
  String get wrong_username_or_password => '用户名或密码无效';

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
  String get open_in_new_tab => '在新标签页中打开';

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
  String get reverse_direction => '反向';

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
  String get profile_feed_empty_own => '你还没有活动。';

  @override
  String profile_feed_empty_other(String username) {
    return '$username还没有活动。';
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
  String get edit_route => '编辑路线';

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
