// The constant names mirror Mochy's YouTubeClient companion object so the two
// files can be diffed when YouTube bumps a version.
// ignore_for_file: constant_identifier_names

/// InnerTube client definitions.
///
/// Every value is copied verbatim from
/// mochy:providers/innertube/src/main/kotlin/com/music/innertube/models/YouTubeClient.kt
/// so a version bump is a one-line change.
library;

const String ORIGIN_YOUTUBE = 'https://www.youtube.com';
const String ORIGIN_YOUTUBE_MUSIC = 'https://music.youtube.com';
const String REFERER_YOUTUBE_MUSIC = '$ORIGIN_YOUTUBE_MUSIC/';
const String API_URL_YOUTUBE_MUSIC = '$ORIGIN_YOUTUBE_MUSIC/youtubei/v1/';
const String USER_AGENT_WEB =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0';

class YouTubeClient {
  const YouTubeClient({
    required this.clientName,
    required this.clientVersion,
    required this.clientId,
    required this.userAgent,
    this.osName,
    this.osVersion,
    this.deviceMake,
    this.deviceModel,
    this.androidSdkVersion,
    this.buildId,
    this.cronetVersion,
    this.packageName,
    this.friendlyName,
    this.loginSupported = false,
    this.loginRequired = false,
    this.useSignatureTimestamp = false,
    this.isEmbedded = false,
    this.useWebPoTokens = false,
    this.apiOrigin = ORIGIN_YOUTUBE_MUSIC,
    this.apiFormatVersion = '1',
    this.clientScreen,
    this.platform,
    this.ownVisitorId = false,
  });

  final String clientName;
  final String clientVersion;

  /// The numeric id sent as `X-YouTube-Client-Name`.
  final String clientId;
  final String userAgent;
  final String? osName;
  final String? osVersion;
  final String? deviceMake;
  final String? deviceModel;
  final String? androidSdkVersion;
  final String? buildId;
  final String? cronetVersion;
  final String? packageName;
  final String? friendlyName;
  final bool loginSupported;
  final bool loginRequired;
  final bool useSignatureTimestamp;
  final bool isEmbedded;
  final bool useWebPoTokens;

  /// Where this client's API lives. The TV and visionOS apps talk to
  /// www.youtube.com; a request signed for the music origin is refused there.
  final String apiOrigin;
  final String apiFormatVersion;
  final String? clientScreen;
  final String? platform;

  /// Mints its own visitor id through `visitor_id` instead of borrowing the
  /// web player's, and gets a fresh one after a bot check.
  final bool ownVisitorId;

  /// Native apps send no Origin or Referer.
  bool get isNativeApp => platform != null;

  /// A short label for logs: the friendly name when there is one.
  String get label => friendlyName ?? clientName;

  /// The InnerTube `context` object, with null fields left out (Mochy
  /// serializes with `explicitNulls = false`).
  Map<String, dynamic> toContext({
    required String gl,
    required String hl,
    String? visitorData,
    String? embedUrl,
  }) {
    final client = <String, dynamic>{
      'clientName': clientName,
      'clientVersion': clientVersion,
      'clientScreen': ?clientScreen,
      'platform': ?platform,
      'osName': ?osName,
      'osVersion': ?osVersion,
      'deviceMake': ?deviceMake,
      'deviceModel': ?deviceModel,
      'androidSdkVersion': ?androidSdkVersion,
      'gl': gl,
      'hl': hl,
      'visitorData': ?visitorData,
      if (clientScreen != null) 'utcOffsetMinutes': 0,
    };
    return {
      'client': client,
      if (isEmbedded && embedUrl != null) 'thirdParty': {'embedUrl': embedUrl},
      'request': {'internalExperimentFlags': <String>[], 'useSsl': true},
      'user': {'lockedSafetyMode': false},
    };
  }

  /// Headers googlevideo expects alongside a stream URL from this client
  /// (port of `YouTubeClient.streamHeaders()` in mochy:utils/YTPlayerUtils.kt).
  Map<String, String> get streamHeaders {
    final origin = switch (clientName) {
      'WEB_REMIX' => 'https://music.youtube.com',
      'WEB_CREATOR' => 'https://studio.youtube.com',
      _ => 'https://www.youtube.com',
    };
    return {
      'User-Agent': userAgent,
      'Accept': '*/*',
      'Accept-Language': 'en-US,en;q=0.9',
      'Referer': '$origin/',
      'Origin': origin,
    };
  }

  @override
  String toString() => 'YouTubeClient($clientName $clientVersion)';

  static const WEB = YouTubeClient(
    clientName: 'WEB',
    clientVersion: '2.20260708.00.00',
    clientId: '1',
    userAgent: USER_AGENT_WEB,
  );

  static const WEB_REMIX = YouTubeClient(
    clientName: 'WEB_REMIX',
    clientVersion: '1.20260707.12.00',
    clientId: '67',
    userAgent: USER_AGENT_WEB,
    loginSupported: true,
    useSignatureTimestamp: true,
    useWebPoTokens: true,
  );

  static const WEB_CREATOR = YouTubeClient(
    clientName: 'WEB_CREATOR',
    clientVersion: '1.20260708.06.00',
    clientId: '62',
    userAgent: USER_AGENT_WEB,
    loginSupported: true,
    loginRequired: true,
    useSignatureTimestamp: true,
  );

  static const TVHTML5 = YouTubeClient(
    clientName: 'TVHTML5',
    clientVersion: '7.20260707.07.00',
    clientId: '7',
    userAgent:
        'Mozilla/5.0(SMART-TV; Linux; Tizen 4.0.0.2) AppleWebkit/605.1.15 (KHTML, like Gecko) SamsungBrowser/9.2 TV Safari/605.1.15',
    loginSupported: true,
    loginRequired: true,
    useSignatureTimestamp: true,
    useWebPoTokens: true,
  );

  static const TVHTML5_SIMPLY_EMBEDDED_PLAYER = YouTubeClient(
    clientName: 'TVHTML5_SIMPLY_EMBEDDED_PLAYER',
    clientVersion: '2.0',
    clientId: '85',
    userAgent:
        'Mozilla/5.0 (PlayStation; PlayStation 4/12.02) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.4 Safari/605.1.15',
    loginSupported: true,
    loginRequired: false,
    useSignatureTimestamp: true,
    isEmbedded: true,
  );

  static const MOBILE = YouTubeClient(
    clientName: 'ANDROID',
    clientVersion: '21.26.364',
    clientId: '3',
    userAgent:
        'com.google.android.youtube/21.26.364 (Linux; U; Android 11) gzip',
    osName: 'Android',
    osVersion: '11',
    loginSupported: true,
    useSignatureTimestamp: true,
  );

  static const ANDROID_VR_NO_AUTH = YouTubeClient(
    clientName: 'ANDROID_VR',
    clientVersion: '1.61.48',
    clientId: '28',
    userAgent:
        'com.google.android.apps.youtube.vr.oculus/1.61.48 (Linux; U; Android 12; en_US; Oculus Quest 3; Build/SQ3A.220605.009.A1; Cronet/132.0.6808.3)',
    loginSupported: false,
    useSignatureTimestamp: false,
  );

  static const ANDROID_VR_1_61_48 = YouTubeClient(
    clientName: 'ANDROID_VR',
    clientVersion: '1.61.48',
    clientId: '28',
    userAgent:
        'com.google.android.apps.youtube.vr.oculus/1.61.48 (Linux; U; Android 12; en_US; Quest 3; Build/SQ3A.220605.009.A1; Cronet/132.0.6808.3)',
    osName: 'Android',
    osVersion: '12',
    deviceMake: 'Oculus',
    deviceModel: 'Quest 3',
    androidSdkVersion: '32',
    buildId: 'SQ3A.220605.009.A1',
    cronetVersion: '132.0.6808.3',
    packageName: 'com.google.android.apps.youtube.vr.oculus',
    friendlyName: 'Android VR 1.61',
    loginSupported: false,
    useSignatureTimestamp: false,
  );

  static const ANDROID_VR_1_65_10 = YouTubeClient(
    clientName: 'ANDROID_VR',
    clientVersion: '1.65.10',
    clientId: '28',
    userAgent:
        'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip',
    osName: 'Android',
    osVersion: '12L',
    deviceMake: 'Oculus',
    deviceModel: 'Quest 3',
    androidSdkVersion: '32',
    buildId: 'SQ3A.220605.009.A1',
    packageName: 'com.google.android.apps.youtube.vr.oculus',
    friendlyName: 'Android VR 1.65',
    loginSupported: false,
    useSignatureTimestamp: false,
  );

  static const ANDROID_VR_1_43_32 = YouTubeClient(
    clientName: 'ANDROID_VR',
    clientVersion: '1.43.32',
    clientId: '28',
    userAgent:
        'com.google.android.apps.youtube.vr.oculus/1.43.32 (Linux; U; Android 12; en_US; Quest 3; Build/SQ3A.220605.009.A1; Cronet/107.0.5284.2)',
    osName: 'Android',
    osVersion: '12',
    deviceMake: 'Oculus',
    deviceModel: 'Quest 3',
    androidSdkVersion: '32',
    buildId: 'SQ3A.220605.009.A1',
    cronetVersion: '107.0.5284.2',
    packageName: 'com.google.android.apps.youtube.vr.oculus',
    friendlyName: 'Android VR 1.43',
    loginSupported: false,
    useSignatureTimestamp: false,
  );

  static const ANDROID_CREATOR = YouTubeClient(
    clientName: 'ANDROID_CREATOR',
    clientVersion: '25.03.101',
    clientId: '14',
    userAgent:
        'com.google.android.apps.youtube.creator/25.03.101 (Linux; U; Android 15; en_US; Pixel 9 Pro Fold; Build/AP3A.241005.015.A2; Cronet/132.0.6779.0)',
    osName: 'Android',
    osVersion: '15',
    deviceMake: 'Google',
    deviceModel: 'Pixel 9 Pro Fold',
    androidSdkVersion: '35',
    buildId: 'AP3A.241005.015.A2',
    cronetVersion: '132.0.6779.0',
    packageName: 'com.google.android.apps.youtube.creator',
    friendlyName: 'Android Studio',
    loginSupported: true,
    useSignatureTimestamp: true,
  );

  /// The YouTube app on Apple Vision Pro, described the way NewPipe describes
  /// it. Talks to www.youtube.com with API format 2 and its own visitor id.
  static const VISIONOS = YouTubeClient(
    clientName: 'VISIONOS',
    clientVersion: '1.04',
    clientId: '101',
    userAgent:
        'com.google.visionos.youtube/1.04(RealityDevice17,1; U; CPU visionOS 26_6_0 like Mac OS X; US)',
    osName: 'visionOS',
    osVersion: '26.6.0.23O770',
    deviceMake: 'Apple',
    deviceModel: 'RealityDevice17,1',
    friendlyName: 'visionOS',
    apiOrigin: ORIGIN_YOUTUBE,
    apiFormatVersion: '2',
    clientScreen: 'WATCH',
    platform: 'MOBILE',
    ownVisitorId: true,
    loginSupported: false,
    useSignatureTimestamp: false,
  );

  static const IPADOS = YouTubeClient(
    clientName: 'IOS',
    clientVersion: '21.03.3',
    clientId: '5',
    userAgent:
        'com.google.ios.youtube/21.03.3 (iPad7,6; U; CPU iPadOS 17_7_10 like Mac OS X; en-US)',
    osName: 'iPadOS',
    osVersion: '17.7.10.21H450',
    deviceMake: 'Apple',
    deviceModel: 'iPad7,6',
    friendlyName: 'iPadOS',
    loginSupported: false,
    useSignatureTimestamp: false,
    packageName: 'com.google.ios.youtube',
  );
}

// Top-level aliases, so callers can write either `WEB_REMIX` or
// `YouTubeClient.WEB_REMIX`.
const WEB = YouTubeClient.WEB;
const WEB_REMIX = YouTubeClient.WEB_REMIX;
const WEB_CREATOR = YouTubeClient.WEB_CREATOR;
const TVHTML5 = YouTubeClient.TVHTML5;
const TVHTML5_SIMPLY_EMBEDDED_PLAYER =
    YouTubeClient.TVHTML5_SIMPLY_EMBEDDED_PLAYER;
const MOBILE = YouTubeClient.MOBILE;
const ANDROID_VR_NO_AUTH = YouTubeClient.ANDROID_VR_NO_AUTH;
const ANDROID_VR_1_61_48 = YouTubeClient.ANDROID_VR_1_61_48;
const ANDROID_VR_1_65_10 = YouTubeClient.ANDROID_VR_1_65_10;
const ANDROID_VR_1_43_32 = YouTubeClient.ANDROID_VR_1_43_32;
const ANDROID_CREATOR = YouTubeClient.ANDROID_CREATOR;
const VISIONOS = YouTubeClient.VISIONOS;
const IPADOS = YouTubeClient.IPADOS;
