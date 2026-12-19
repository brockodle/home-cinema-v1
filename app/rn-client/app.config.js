/**
 * Expo config — allows LAN HTTP in release APKs and bakes Home Cinema URLs/keys
 * from EXPO_PUBLIC_* (package scripts copy these from the repo-root .env).
 */
const appJson = require('./app.json');

function str(v) {
  return typeof v === 'string' && v.trim() ? v.trim() : '';
}

module.exports = () => {
  const expo = appJson.expo ?? {};
  const baseUrl =
    str(process.env.EXPO_PUBLIC_HOMECINEMA_BASE_URL) ||
    str(process.env.HOMECINEMA_BASE_URL) ||
    'http://nas.example:8787';
  const publicUrl =
    str(process.env.EXPO_PUBLIC_HOMECINEMA_PUBLIC_URL) ||
    str(process.env.PUBLIC_APP_URL);
  const immichApiKey =
    str(process.env.EXPO_PUBLIC_IMMICH_API_KEY) ||
    str(process.env.IMMICH_API_KEY);
  const immichBaseUrl =
    str(process.env.EXPO_PUBLIC_IMMICH_BASE_URL) ||
    str(process.env.IMMICH_BASE_URL);

  const plugins = [
    ...((expo.plugins || []).filter(
      (p) =>
        p !== 'expo-build-properties' &&
        !(Array.isArray(p) && p[0] === 'expo-build-properties') &&
        p !== './plugins/withCleartextNetworkSecurity' &&
        !(Array.isArray(p) && p[0] === './plugins/withCleartextNetworkSecurity') &&
        p !== './plugins/withAndroidAutoMedia' &&
        !(Array.isArray(p) && p[0] === './plugins/withAndroidAutoMedia') &&
        p !== 'expo-video' &&
        !(Array.isArray(p) && p[0] === 'expo-video'),
    )),
    [
      'expo-video',
      {
        supportsBackgroundPlayback: true,
        supportsPictureInPicture: true,
      },
    ],
    [
      'expo-build-properties',
      {
        android: {
          usesCleartextTraffic: true,
        },
      },
    ],
    './plugins/withCleartextNetworkSecurity',
    './plugins/withAndroidAutoMedia',
  ];

  return {
    ...expo,
    plugins,
    ios: {
      ...(expo.ios ?? {}),
      infoPlist: {
        ...((expo.ios && expo.ios.infoPlist) || {}),
        UIBackgroundModes: [
          ...new Set([
            ...(((expo.ios && expo.ios.infoPlist && expo.ios.infoPlist.UIBackgroundModes) ||
              [])),
            'audio',
          ]),
        ],
        NSAppTransportSecurity: {
          NSAllowsArbitraryLoads: true,
          NSAllowsLocalNetworking: true,
        },
      },
    },
    android: {
      ...(expo.android ?? {}),
      usesCleartextTraffic: true,
      permissions: [
        ...new Set([
          ...((expo.android && expo.android.permissions) || []),
          'INTERNET',
          'ACCESS_NETWORK_STATE',
          'FOREGROUND_SERVICE',
          'FOREGROUND_SERVICE_MEDIA_PLAYBACK',
          'WAKE_LOCK',
        ]),
      ],
    },
    extra: {
      ...(expo.extra ?? {}),
      homeCinema: {
        baseUrl,
        publicUrl,
        immichApiKey,
        immichBaseUrl,
      },
    },
  };
};
