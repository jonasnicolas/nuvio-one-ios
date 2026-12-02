// GENERATED from the upstream source (innertube/utils/Constants.kt).
// InnerTube client identities exactly as Nuvio One ships them. Do not hand-edit;
// regenerate when upstream bumps client versions.

enum InnerTubeConstants {
    static let apiBase = "https://youtubei.googleapis.com"
    static let visionOS = InnerTubeClientInfo(name: "VISIONOS", version: "1.02", userAgent: "com.google.visionosyoutube/1.02 (RealityDevice14,1; U; CPU visionOS 26_6_1 like Mac OS X; en_US) gzip", apiKey: nil, clientId: "101", deviceMake: "Apple", deviceModel: "RealityDevice14,1", osName: "visionOS", osVersion: "26.6.1")
    static let ios = InnerTubeClientInfo(name: "iOS", version: "21.26.4", userAgent: "com.google.ios.youtube/21.26.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)", apiKey: nil, clientId: "5", deviceMake: "Apple", deviceModel: "iPhone16,2", osName: "iPhone", osVersion: "18.3.2.22D82")
    static let web = InnerTubeClientInfo(name: "WEB", version: "2.20260907.06.00", userAgent: nil, apiKey: "AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8", clientId: "1", deviceMake: nil, deviceModel: nil, osName: nil, osVersion: nil)
    static let mweb = InnerTubeClientInfo(name: "MWEB", version: "2.20260907.05.00", userAgent: "Mozilla/5.0 (iPad; CPU OS 16_7_10 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 Mobile/15E148 Safari/604.1,gzip(gfe)", apiKey: nil, clientId: "2", deviceMake: nil, deviceModel: nil, osName: nil, osVersion: nil)
    static let android = InnerTubeClientInfo(name: "ANDROID", version: "21.26.364", userAgent: "com.google.android.youtube/21.26.364 (Linux; U; Android 11) gzip", apiKey: nil, clientId: "3", deviceMake: nil, deviceModel: nil, osName: "Android", osVersion: "11")
    static let androidVR = InnerTubeClientInfo(name: "ANDROID_VR", version: "1.65.10", userAgent: "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip", apiKey: nil, clientId: "28", deviceMake: "Oculus", deviceModel: "Quest 3", osName: "Android", osVersion: "12")
    static let tvhtml5 = InnerTubeClientInfo(name: "TVHTML5", version: "7.20260901.15.00", userAgent: "Mozilla/5.0 (ChromiumStylePlatform) Cobalt/25.lts.30.1034943-gold (unlike Gecko), Unknown_TV_Unknown_0/Unknown (Unknown, Unknown)", apiKey: nil, clientId: "7", deviceMake: nil, deviceModel: nil, osName: nil, osVersion: nil)

    /// DefaultHeaders.USER_AGENT_TV (= USER_AGENT_FIRE_TV in the source's
    /// googlecommon/common/helpers/DefaultHeaders.kt): the UA the source's
    /// BrowseApi.getBrowseResultTV sends for every TV browse.
    static let tvBrowseUserAgent = "Mozilla/5.0 (Linux armeabi-v7a; Android 7.1.2; Fire OS 6.0) Cobalt/22.lts.3.306369-gold (unlike Gecko) v8/8.8.278.8-jit gles Starboard/13, Amazon_ATV_mediatek8695_2019/NS6294 (Amazon, AFTMM, Wireless) com.amazon.firetv.youtube/22.3.r2.v66.0"
}
