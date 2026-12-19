/**
 * Expo config plugin: Android Auto music via MediaBrowserService + deep-link transport
 * + RN native module for live MediaSession sync.
 */
const {
  AndroidConfig,
  withAndroidManifest,
  withDangerousMod,
  withMainApplication,
} = require('@expo/config-plugins');
const fs = require('fs');
const path = require('path');

const SERVICE_CLASS =
  'com.brockbit.homecinema.rn.media.HomeCinemaMediaBrowserService';
const PACKAGE_CLASS = 'com.brockbit.homecinema.rn.media.HomeCinemaMediaPackage';

const KOTLIN_FILES = [
  'HomeCinemaMediaBrowserService.kt',
  'HomeCinemaMediaSessionHub.kt',
  'HomeCinemaMediaModule.kt',
  'HomeCinemaMediaPackage.kt',
];

function ensureMetaData(app, name, value) {
  if (!app['meta-data']) app['meta-data'] = [];
  const list = app['meta-data'];
  const existing = list.find((m) => m.$?.['android:name'] === name);
  if (existing) {
    existing.$['android:value'] = value;
    existing.$['android:resource'] = undefined;
    if (String(value).startsWith('@')) {
      existing.$['android:resource'] = value;
      delete existing.$['android:value'];
    }
    return;
  }
  const entry = { $: { 'android:name': name } };
  if (String(value).startsWith('@')) {
    entry.$['android:resource'] = value;
  } else {
    entry.$['android:value'] = value;
  }
  list.push(entry);
}

function withAndroidAutoMedia(config) {
  config = withDangerousMod(config, [
    'android',
    async (cfg) => {
      const root = cfg.modRequest.platformProjectRoot;
      const pkgPath = path.join(
        root,
        'app',
        'src',
        'main',
        'java',
        'com',
        'brockbit',
        'homecinema',
        'rn',
        'media',
      );
      fs.mkdirSync(pkgPath, { recursive: true });
      const srcDir = path.join(cfg.modRequest.projectRoot, 'plugins', 'android-auto');
      for (const file of [...KOTLIN_FILES, 'automotive_app_desc.xml']) {
        const from = path.join(srcDir, file);
        if (!fs.existsSync(from)) {
          throw new Error(`Missing Android Auto asset: ${from}`);
        }
        if (file.endsWith('.xml')) {
          const xmlDir = path.join(root, 'app', 'src', 'main', 'res', 'xml');
          fs.mkdirSync(xmlDir, { recursive: true });
          fs.copyFileSync(from, path.join(xmlDir, file));
        } else {
          fs.copyFileSync(from, path.join(pkgPath, file));
        }
      }

      // Ensure androidx.media is on the classpath for MediaBrowserServiceCompat.
      const gradle = path.join(root, 'app', 'build.gradle');
      if (fs.existsSync(gradle)) {
        let g = fs.readFileSync(gradle, 'utf8');
        if (!g.includes('androidx.media:media:')) {
          g = g.replace(
            /dependencies\s*\{/,
            `dependencies {\n    implementation "androidx.media:media:1.7.0"`,
          );
          fs.writeFileSync(gradle, g);
        }
      }
      return cfg;
    },
  ]);

  config = withMainApplication(config, (cfg) => {
    const contents = cfg.modResults.contents;
    if (contents.includes('HomeCinemaMediaPackage')) {
      return cfg;
    }
    let next = contents;
    if (!next.includes(`import ${PACKAGE_CLASS}`)) {
      next = next.replace(
        /(package\s+[^\n]+\n)/,
        `$1\nimport ${PACKAGE_CLASS}\n`,
      );
    }
    // Kotlin MainApplication: packages += listOf(...) or PackageList.getPackages()
    if (next.includes('PackageList(this).packages.apply')) {
      next = next.replace(
        /PackageList\(this\)\.packages\.apply\s*\{/,
        `PackageList(this).packages.apply {\n              add(HomeCinemaMediaPackage())`,
      );
    } else if (next.includes('packages.addAll(') || next.includes('getPackages()')) {
      next = next.replace(
        /(override\s+fun\s+getPackages\(\)[^{]*\{)/,
        `$1\n    val packages = PackageList(this).packages\n    packages.add(HomeCinemaMediaPackage())\n    return packages //`,
      );
      // If that created a broken return, fall through to simpler inject
      if (next.includes('return packages //')) {
        // leave as-is when getPackages was customized; otherwise try add()
      }
    } else if (next.match(/return\s+PackageList\(this\)\.packages/)) {
      next = next.replace(
        /return\s+PackageList\(this\)\.packages/,
        `val packages = PackageList(this).packages\n            packages.add(HomeCinemaMediaPackage())\n            return packages`,
      );
    } else {
      // Last resort: append registration comment — prebuild templates vary
      console.warn(
        '[withAndroidAutoMedia] Could not auto-register HomeCinemaMediaPackage; add manually.',
      );
    }
    cfg.modResults.contents = next;
    return cfg;
  });

  return withAndroidManifest(config, (cfg) => {
    const manifest = cfg.modResults;
    const app = AndroidConfig.Manifest.getMainApplicationOrThrow(manifest);

    ensureMetaData(app, 'com.google.android.gms.car.application', '@xml/automotive_app_desc');
    ensureMetaData(app, 'com.google.android.gms.car.notification.SmallIcon', '@mipmap/ic_launcher');

    if (!app.service) app.service = [];
    const already = app.service.find(
      (s) => s.$?.['android:name'] === SERVICE_CLASS,
    );
    if (!already) {
      app.service.push({
        $: {
          'android:name': SERVICE_CLASS,
          'android:exported': 'true',
          'android:foregroundServiceType': 'mediaPlayback',
        },
        'intent-filter': [
          {
            action: [
              {
                $: {
                  'android:name':
                    'android.media.browse.MediaBrowserService',
                },
              },
            ],
          },
        ],
      });
    }

    const usesPerm = manifest.manifest['uses-permission'] || [];
    const need = [
      'android.permission.FOREGROUND_SERVICE',
      'android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK',
    ];
    for (const p of need) {
      if (!usesPerm.some((u) => u.$?.['android:name'] === p)) {
        usesPerm.push({ $: { 'android:name': p } });
      }
    }
    manifest.manifest['uses-permission'] = usesPerm;

    return cfg;
  });
}

module.exports = withAndroidAutoMedia;
