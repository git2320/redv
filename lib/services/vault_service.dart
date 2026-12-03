import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/utils.dart';
import '../data/models.dart';

enum PinResult { real, decoy, wrong }

/// Encrypted, PIN/biometric-gated vault.
///
/// Files are sealed with AES-GCM using a random 256-bit key that lives in the
/// Android Keystore-backed secure storage. The PIN and optional decoy PIN are
/// only gates; losing the key means losing the files, by design.
class VaultService extends ChangeNotifier {
  VaultService();

  static const _secureKey = 'vault_key_v1';
  static const _prefsPinSalt = 'vault_pin_salt';
  static const _prefsPinHash = 'vault_pin_hash';
  static const _prefsDecoySalt = 'vault_decoy_salt';
  static const _prefsDecoyHash = 'vault_decoy_hash';
  static const _prefsBiometric = 'vault_biometric';

  final _secure = const FlutterSecureStorage();
  final _auth = LocalAuthentication();

  enc.Encrypter? _encrypter;
  SharedPreferences? _prefs;
  String? _vaultDir;
  String? _thumbDir;
  bool _unlocked = false;
  bool _decoySession = false;
  bool _biometricEnabled = false;

  bool get unlocked => _unlocked;
  bool get decoySession => _decoySession;
  bool get biometricEnabled => _biometricEnabled;
  String? get vaultDir => _vaultDir;

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    _biometricEnabled = _prefs!.getBool(_prefsBiometric) ?? false;
    final support = await getApplicationSupportDirectory();
    _vaultDir = p.join(support.path, 'vault');
    _thumbDir = p.join(support.path, 'vault_thumbs');
    for (final dir in [_vaultDir!, _thumbDir!]) {
      final d = Directory(dir);
      if (!await d.exists()) await d.create(recursive: true);
    }
    await _loadKey();
  }

  Future<void> _loadKey() async {
    var stored = await _secure.read(key: _secureKey);
    if (stored == null) {
      final random = enc.IV.fromSecureRandom(32);
      stored = base64Encode(random.bytes);
      await _secure.write(key: _secureKey, value: stored);
    }
    final keyBytes = base64Decode(stored);
    final key = enc.Key(Uint8List.fromList(keyBytes));
    _encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.gcm));
  }

  bool get hasPin => (_prefs?.getString(_prefsPinHash) ?? '').isNotEmpty;
  bool get hasDecoyPin => (_prefs?.getString(_prefsDecoyHash) ?? '').isNotEmpty;

  String _hash(String salt, String pin) => sha256.convert(utf8.encode('$salt:$pin')).toString();

  Future<void> setPin(String pin, {bool decoy = false}) async {
    final salt = base64Encode(enc.IV.fromSecureRandom(16).bytes);
    final hash = _hash(salt, pin);
    final prefs = _prefs!;
    await prefs.setString(decoy ? _prefsDecoySalt : _prefsPinSalt, salt);
    await prefs.setString(decoy ? _prefsDecoyHash : _prefsPinHash, hash);
    notifyListeners();
  }

  Future<void> clearPin({bool decoy = false}) async {
    final prefs = _prefs!;
    await prefs.remove(decoy ? _prefsDecoySalt : _prefsPinSalt);
    await prefs.remove(decoy ? _prefsDecoyHash : _prefsPinHash);
    notifyListeners();
  }

  PinResult verifyPin(String pin) {
    final prefs = _prefs!;
    final salt = prefs.getString(_prefsPinSalt);
    final hash = prefs.getString(_prefsPinHash);
    if (salt != null && hash != null && _hash(salt, pin) == hash) {
      _unlocked = true;
      _decoySession = false;
      notifyListeners();
      return PinResult.real;
    }
    final dSalt = prefs.getString(_prefsDecoySalt);
    final dHash = prefs.getString(_prefsDecoyHash);
    if (dSalt != null && dHash != null && _hash(dSalt, pin) == dHash) {
      _unlocked = true;
      _decoySession = true;
      notifyListeners();
      return PinResult.decoy;
    }
    return PinResult.wrong;
  }

  Future<void> setBiometric(bool enabled) async {
    if (enabled) {
      final ok = await _availableBiometrics();
      if (!ok) return;
    }
    _biometricEnabled = enabled;
    await _prefs?.setBool(_prefsBiometric, enabled);
    notifyListeners();
  }

  Future<bool> _availableBiometrics() async {
    try {
      final supported = await _auth.isDeviceSupported();
      final canCheck = await _auth.canCheckBiometrics;
      return supported && canCheck;
    } catch (_) {
      return false;
    }
  }

  Future<bool> unlockWithBiometrics() async {
    try {
      final ok = await _auth.authenticate(
        localizedReason: 'Unlock your redv Vault',
        biometricOnly: true,
        persistAcrossBackgrounding: true,
      );
      if (ok) {
        _unlocked = true;
        _decoySession = false;
        notifyListeners();
      }
      return ok;
    } catch (_) {
      return false;
    }
  }

  void lock() {
    _unlocked = false;
    _decoySession = false;
    notifyListeners();
  }

  Future<MediaItem> encryptIntoVault(MediaItem item) async {
    final encrypter = _encrypter!;
    final source = File(item.path);
    if (!await source.exists()) throw Exception('File is missing');
    final idPart = item.id ?? DateTime.now().microsecondsSinceEpoch;
    final ext = p.extension(item.path);
    final blobPath = p.join(_vaultDir!, '$idPart$ext.rvlt');

    final bytes = await source.readAsBytes();
    final iv = enc.IV.fromSecureRandom(12);
    final encrypted = encrypter.encryptBytes(bytes, iv: iv);
    final sink = File(blobPath).openWrite();
    sink.add(utf8.encode('RVL1'));
    sink.add([iv.bytes.length]);
    sink.add(iv.bytes);
    sink.add(encrypted.bytes);
    await sink.close();

    String? thumb;
    final oldThumb = item.thumbPath;
    if (oldThumb != null) {
      final tf = File(oldThumb);
      if (await tf.exists()) {
        thumb = p.join(_thumbDir!, '${item.id ?? DateTime.now().microsecondsSinceEpoch}.jpg');
        await tf.copy(thumb);
      }
    }

    await source.delete();
    return item.copyWith(path: blobPath, thumbPath: thumb, vaulted: true);
  }

  Future<MediaItem> decryptFromVault(MediaItem item, String targetDir) async {
    final encrypter = _encrypter!;
    final blob = await File(item.path).readAsBytes();
    if (blob.length < 8 || String.fromCharCodes(blob.sublist(0, 4)) != 'RVL1') {
      throw Exception('Not a vault blob (bad magic)');
    }
    final ivLen = blob[4];
    final iv = enc.IV(Uint8List.fromList(blob.sublist(5, 5 + ivLen)));
    final cipher = blob.sublist(5 + ivLen);
    final clear = encrypter.decryptBytes(enc.Encrypted(Uint8List.fromList(cipher)), iv: iv);

    final stem = p.basenameWithoutExtension(item.path);
    var ext = p.extension(stem);
    if (ext.isEmpty) {
      ext = switch (item.kind) {
        MediaKind.image => '.jpg',
        MediaKind.gif => '.gif',
        MediaKind.audio => '.mp3',
        MediaKind.video => '.mp4',
      };
    }
    final baseName = ext.isEmpty ? stem : p.basenameWithoutExtension(stem);
    final target = uniquePath(targetDir, baseName, ext);
    await File(target).writeAsBytes(clear, flush: true);
    return item.copyWith(path: target, vaulted: false);
  }

  /// Decrypts a vault item to a throwaway file for playback.
  Future<File> openForPlayback(MediaItem item) async {
    final cache = Directory(p.join(Directory.systemTemp.path, 'redv_vault_cache'));
    if (!await cache.exists()) await cache.create(recursive: true);
    final out = p.join(cache.path, p.basenameWithoutExtension(item.path));
    final existing = File(out);
    if (await existing.exists() && await existing.length() > 0) return existing;
    final encrypter = _encrypter!;
    final blob = await File(item.path).readAsBytes();
    final ivLen = blob[4];
    final iv = enc.IV(Uint8List.fromList(blob.sublist(5, 5 + ivLen)));
    final clear = encrypter.decryptBytes(enc.Encrypted(Uint8List.fromList(blob.sublist(5 + ivLen))), iv: iv);
    await existing.writeAsBytes(clear, flush: true);
    return existing;
  }

  Future<void> wipeCache() async {
    try {
      final cache = Directory(p.join(Directory.systemTemp.path, 'redv_vault_cache'));
      if (await cache.exists()) await cache.delete(recursive: true);
    } catch (_) {}
  }
}
