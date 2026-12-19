import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';

/// Minimal playback surface for MPRIS (Linux desktop media keys).
abstract class MprisTransport {
  bool get isPlaying;
  bool get canControl;
  Duration get position;
  Duration get duration;
  double get volume; // 0..1
  String get title;
  String get artistOrShow;

  Future<void> play();
  Future<void> pause();
  Future<void> playPause();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume); // 0..1
  Future<void> skipNext();
}

class _MprisMediaPlayerObject extends DBusObject {
  _MprisMediaPlayerObject(this.service)
      : super(DBusObjectPath('/org/mpris/MediaPlayer2'));

  final MprisPlaybackService service;

  static const _playerIface = 'org.mpris.MediaPlayer2.Player';
  static const _rootIface = 'org.mpris.MediaPlayer2';

  @override
  List<DBusIntrospectInterface> introspect() {
    return [
      DBusIntrospectInterface(
        _rootIface,
        properties: [
          DBusIntrospectProperty(
            'CanQuit',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'Fullscreen',
            DBusSignature('b'),
            access: DBusPropertyAccess.readwrite,
          ),
          DBusIntrospectProperty(
            'CanSetFullscreen',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanRaise',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'HasTrackList',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'Identity',
            DBusSignature('s'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'DesktopEntry',
            DBusSignature('s'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'SupportedUriSchemes',
            DBusSignature('as'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'SupportedMimeTypes',
            DBusSignature('as'),
            access: DBusPropertyAccess.read,
          ),
        ],
      ),
      DBusIntrospectInterface(
        _playerIface,
        methods: [
          DBusIntrospectMethod('Next'),
          DBusIntrospectMethod('Previous'),
          DBusIntrospectMethod('Pause'),
          DBusIntrospectMethod('PlayPause'),
          DBusIntrospectMethod('Stop'),
          DBusIntrospectMethod('Play'),
          DBusIntrospectMethod('Seek', args: [
            DBusIntrospectArgument(
              DBusSignature('x'),
              DBusArgumentDirection.in_,
              name: 'Offset',
            ),
          ]),
          DBusIntrospectMethod('SetPosition', args: [
            DBusIntrospectArgument(
              DBusSignature('o'),
              DBusArgumentDirection.in_,
              name: 'TrackId',
            ),
            DBusIntrospectArgument(
              DBusSignature('x'),
              DBusArgumentDirection.in_,
              name: 'Position',
            ),
          ]),
          DBusIntrospectMethod('OpenUri', args: [
            DBusIntrospectArgument(
              DBusSignature('s'),
              DBusArgumentDirection.in_,
              name: 'Uri',
            ),
          ]),
        ],
        properties: [
          DBusIntrospectProperty(
            'PlaybackStatus',
            DBusSignature('s'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'LoopStatus',
            DBusSignature('s'),
            access: DBusPropertyAccess.readwrite,
          ),
          DBusIntrospectProperty(
            'Rate',
            DBusSignature('d'),
            access: DBusPropertyAccess.readwrite,
          ),
          DBusIntrospectProperty(
            'Shuffle',
            DBusSignature('b'),
            access: DBusPropertyAccess.readwrite,
          ),
          DBusIntrospectProperty(
            'Metadata',
            DBusSignature('a{sv}'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'Volume',
            DBusSignature('d'),
            access: DBusPropertyAccess.readwrite,
          ),
          DBusIntrospectProperty(
            'Position',
            DBusSignature('x'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'MinimumRate',
            DBusSignature('d'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'MaximumRate',
            DBusSignature('d'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanGoNext',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanGoPrevious',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanPlay',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanPause',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanSeek',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanControl',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
        ],
      ),
    ];
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall methodCall) async {
    return service.handleMethodCall(methodCall);
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    return service.getProperty(interface, name);
  }

  @override
  Future<DBusMethodResponse> setProperty(
    String interface,
    String name,
    DBusValue value,
  ) async {
    return service.setProperty(interface, name, value);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async {
    return service.getAllProperties(interface);
  }
}

/// Linux MPRIS D-Bus server (`org.mpris.MediaPlayer2.homecinema`).
class MprisPlaybackService {
  MprisPlaybackService();

  static const _busName = 'org.mpris.MediaPlayer2.homecinema';

  DBusClient? _client;
  _MprisMediaPlayerObject? _object;
  bool _registered = false;
  MprisTransport? _transport;
  Timer? _positionTimer;

  bool get isActive => _registered && _transport != null;

  Future<void> attach(MprisTransport transport) async {
    if (!Platform.isLinux) return;
    _transport = transport;
    if (_registered) {
      await _emitPropertiesChanged();
      return;
    }
    try {
      _client = DBusClient.session();
      final reply = await _client!.requestName(_busName);
      if (reply != DBusRequestNameReply.primaryOwner) {
        debugPrint('[HomeCinema] MPRIS name not acquired: $reply');
        return;
      }
      _object = _MprisMediaPlayerObject(this);
      await _client!.registerObject(_object!);
      _registered = true;
      _positionTimer ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => unawaited(_emitPropertiesChanged()),
      );
      await _emitPropertiesChanged();
    } catch (e) {
      debugPrint('[HomeCinema] MPRIS register failed: $e');
    }
  }

  void detach() {
    _transport = null;
    unawaited(_emitPropertiesChanged());
  }

  Future<void> dispose() async {
    _positionTimer?.cancel();
    _positionTimer = null;
    _transport = null;
    if (_object != null && _client != null) {
      try {
        await _client!.unregisterObject(_object!);
      } catch (_) {}
      _object = null;
    }
    if (_client != null) {
      try {
        await _client!.releaseName(_busName);
        await _client!.close();
      } catch (_) {}
      _client = null;
    }
    _registered = false;
  }

  Future<void> _emitPropertiesChanged() async {
    final object = _object;
  if (object == null) return;
    await object.emitPropertiesChanged(
      'org.mpris.MediaPlayer2.Player',
      changedProperties: {
        'PlaybackStatus': DBusString(_playbackStatus),
        'Metadata': _metadataValue(),
        'Volume': DBusDouble(_transport?.volume ?? 0),
        'Position': DBusInt64(_positionMicros),
        'CanControl': DBusBoolean(_transport?.canControl ?? false),
        'CanPlay': DBusBoolean(_transport?.canControl ?? false),
        'CanPause': DBusBoolean(_transport?.canControl ?? false),
        'CanSeek': DBusBoolean(_transport?.canControl ?? false),
      },
    );
  }

  String get _playbackStatus {
    final t = _transport;
    if (t == null) return 'Stopped';
    if (t.isPlaying) return 'Playing';
    return 'Paused';
  }

  int get _positionMicros => (_transport?.position.inMicroseconds ?? 0);

  DBusDict _metadataValue() {
    final t = _transport;
    final title = t?.title ?? '';
    final artist = t?.artistOrShow ?? '';
    final length = t?.duration.inMicroseconds ?? 0;
    return DBusDict.stringVariant({
      'mpris:trackid': DBusObjectPath('/org/mpris/MediaPlayer2/Track/1'),
      'xesam:title': DBusString(title),
      'xesam:artist': DBusArray.string([artist]),
      'mpris:length': DBusInt64(length),
    });
  }

  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    if (interface == 'org.mpris.MediaPlayer2') {
      switch (name) {
        case 'CanQuit':
          return DBusGetPropertyResponse(DBusBoolean(false));
        case 'Fullscreen':
          return DBusGetPropertyResponse(DBusBoolean(false));
        case 'CanSetFullscreen':
          return DBusGetPropertyResponse(DBusBoolean(false));
        case 'CanRaise':
          return DBusGetPropertyResponse(DBusBoolean(false));
        case 'HasTrackList':
          return DBusGetPropertyResponse(DBusBoolean(false));
        case 'Identity':
          return DBusGetPropertyResponse(DBusString('Home Cinema'));
        case 'DesktopEntry':
          return DBusGetPropertyResponse(DBusString('homecinema'));
        case 'SupportedUriSchemes':
          return DBusGetPropertyResponse(DBusArray.string(const []));
        case 'SupportedMimeTypes':
          return DBusGetPropertyResponse(DBusArray.string(const []));
      }
    }
    if (interface == 'org.mpris.MediaPlayer2.Player') {
      switch (name) {
        case 'PlaybackStatus':
          return DBusGetPropertyResponse(DBusString(_playbackStatus));
        case 'LoopStatus':
          return DBusGetPropertyResponse(DBusString('None'));
        case 'Rate':
          return DBusGetPropertyResponse(DBusDouble(1.0));
        case 'Shuffle':
          return DBusGetPropertyResponse(DBusBoolean(false));
        case 'Metadata':
          return DBusGetPropertyResponse(_metadataValue());
        case 'Volume':
          return DBusGetPropertyResponse(DBusDouble(_transport?.volume ?? 0));
        case 'Position':
          return DBusGetPropertyResponse(DBusInt64(_positionMicros));
        case 'MinimumRate':
          return DBusGetPropertyResponse(DBusDouble(1.0));
        case 'MaximumRate':
          return DBusGetPropertyResponse(DBusDouble(1.0));
        case 'CanGoNext':
          return DBusGetPropertyResponse(DBusBoolean(false));
        case 'CanGoPrevious':
          return DBusGetPropertyResponse(DBusBoolean(false));
        case 'CanPlay':
        case 'CanPause':
        case 'CanSeek':
        case 'CanControl':
          return DBusGetPropertyResponse(
            DBusBoolean(_transport?.canControl ?? false),
          );
      }
    }
    return DBusMethodErrorResponse.unknownProperty();
  }

  Future<DBusMethodResponse> setProperty(
    String interface,
    String name,
    DBusValue value,
  ) async {
    if (interface == 'org.mpris.MediaPlayer2.Player' && name == 'Volume') {
      final t = _transport;
      if (t != null && t.canControl) {
        await t.setVolume(value.asDouble().clamp(0.0, 1.0));
        await _emitPropertiesChanged();
        return DBusMethodSuccessResponse();
      }
    }
    return DBusMethodErrorResponse.propertyReadOnly();
  }

  Future<DBusMethodResponse> getAllProperties(String interface) async {
    if (interface == 'org.mpris.MediaPlayer2') {
      return DBusGetAllPropertiesResponse({
        'CanQuit': DBusBoolean(false),
        'Fullscreen': DBusBoolean(false),
        'CanSetFullscreen': DBusBoolean(false),
        'CanRaise': DBusBoolean(false),
        'HasTrackList': DBusBoolean(false),
        'Identity': DBusString('Home Cinema'),
        'DesktopEntry': DBusString('homecinema'),
        'SupportedUriSchemes': DBusArray.string(const []),
        'SupportedMimeTypes': DBusArray.string(const []),
      });
    }
    if (interface == 'org.mpris.MediaPlayer2.Player') {
      return DBusGetAllPropertiesResponse({
        'PlaybackStatus': DBusString(_playbackStatus),
        'LoopStatus': DBusString('None'),
        'Rate': DBusDouble(1.0),
        'Shuffle': DBusBoolean(false),
        'Metadata': _metadataValue(),
        'Volume': DBusDouble(_transport?.volume ?? 0),
        'Position': DBusInt64(_positionMicros),
        'MinimumRate': DBusDouble(1.0),
        'MaximumRate': DBusDouble(1.0),
        'CanGoNext': DBusBoolean(false),
        'CanGoPrevious': DBusBoolean(false),
        'CanPlay': DBusBoolean(_transport?.canControl ?? false),
        'CanPause': DBusBoolean(_transport?.canControl ?? false),
        'CanSeek': DBusBoolean(_transport?.canControl ?? false),
        'CanControl': DBusBoolean(_transport?.canControl ?? false),
      });
    }
    return DBusMethodErrorResponse.unknownInterface();
  }

  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    final t = _transport;
    if (t == null || !t.canControl) {
      return DBusMethodErrorResponse.notSupported();
    }
    if (call.interface != 'org.mpris.MediaPlayer2.Player') {
      return DBusMethodErrorResponse.unknownInterface();
    }
    switch (call.name) {
      case 'Play':
        await t.play();
        await _emitPropertiesChanged();
        return DBusMethodSuccessResponse();
      case 'Pause':
        await t.pause();
        await _emitPropertiesChanged();
        return DBusMethodSuccessResponse();
      case 'PlayPause':
        await t.playPause();
        await _emitPropertiesChanged();
        return DBusMethodSuccessResponse();
      case 'Stop':
        await t.stop();
        await _emitPropertiesChanged();
        return DBusMethodSuccessResponse();
      case 'Next':
        await t.skipNext();
        await _emitPropertiesChanged();
        return DBusMethodSuccessResponse();
      case 'Seek':
        final offset = call.values.isNotEmpty ? call.values.first.asInt64() : 0;
        final target = t.position + Duration(microseconds: offset);
        await t.seek(target < Duration.zero ? Duration.zero : target);
        await _emitPropertiesChanged();
        return DBusMethodSuccessResponse();
      case 'SetPosition':
        if (call.values.length >= 2) {
          final micros = call.values[1].asInt64();
          await t.seek(Duration(microseconds: micros));
          await _emitPropertiesChanged();
        }
        return DBusMethodSuccessResponse();
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
  }
}

final mprisPlaybackService = MprisPlaybackService();
