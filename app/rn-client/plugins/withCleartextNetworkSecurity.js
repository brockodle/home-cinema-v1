/**
 * Expo config plugin: allow cleartext HTTP to the LAN Home Cinema server.
 * `android.usesCleartextTraffic` alone is not enough on some Expo/EAS APKs.
 */
const {
  AndroidConfig,
  withAndroidManifest,
  withDangerousMod,
} = require('@expo/config-plugins');
const fs = require('fs');
const path = require('path');

const CONFIG_NAME = 'network_security_config';

function withCleartextNetworkSecurity(config) {
  config = withDangerousMod(config, [
    'android',
    async (cfg) => {
      const projectRoot = cfg.modRequest.projectRoot;
      const src = path.join(projectRoot, 'android-network-security-config.xml');
      const destDir = path.join(
        cfg.modRequest.platformProjectRoot,
        'app',
        'src',
        'main',
        'res',
        'xml',
      );
      const dest = path.join(destDir, `${CONFIG_NAME}.xml`);
      if (!fs.existsSync(src)) {
        throw new Error(`Missing ${src}`);
      }
      fs.mkdirSync(destDir, { recursive: true });
      fs.copyFileSync(src, dest);
      return cfg;
    },
  ]);

  return withAndroidManifest(config, (cfg) => {
    const app = AndroidConfig.Manifest.getMainApplicationOrThrow(
      cfg.modResults,
    );
    app.$['android:usesCleartextTraffic'] = 'true';
    app.$['android:networkSecurityConfig'] = `@xml/${CONFIG_NAME}`;
    return cfg;
  });
}

module.exports = withCleartextNetworkSecurity;
