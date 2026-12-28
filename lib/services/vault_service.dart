import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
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

  String _hash(String salt, String pin) =>
      sha256.convert(utf8.encode('$salt:$pin')).toString();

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

  /// Plaintext chunk size. Files are sealed one chunk at a time so that a
  /// multi-gigabyte video never has to fit in memory.
  static const _chunkSize = 2 * 1024 * 1024;

  Future<MediaItem> encryptIntoVault(MediaItem item) async {
    final encrypter = _encrypter;
    if (encrypter == null) throw Exception('Vault is not ready');
    final source = File(item.path);
    if (!await source.exists()) throw Exception('File is missing');
    final idPart = item.id ?? DateTime.now().microsecondsSinceEpoch;
    final ext = p.extension(item.path);
    final blobPath = p.join(_vaultDir!, '$idPart$ext.rvlt');

    final raf = await source.open();
    final sink = File(blobPath).openWrite();
    var ok = false;
    try {
      sink.add(utf8.encode('RVL2'));
      final total = await raf.length();
      var offset = 0;
      while (offset < total) {
        final take = math.min(_chunkSize, total - offset);
        final chunk = await raf.read(take);
        if (chunk.isEmpty) break;
        final iv = enc.IV.fromSecureRandom(12);
        final sealed = encrypter.encryptBytes(chunk, iv: iv);
        final payload = Uint8List(12 + sealed.bytes.length)
          ..setRange(0, 12, iv.bytes)
          ..setRange(12, 12 + sealed.bytes.length, sealed.bytes);
        final header = Uint8List(4);
        ByteData.sublistView(header).setUint32(0, payload.length);
        sink.add(header);
        sink.add(payload);
        offset += take;
      }
      await sink.flush();
      ok = true;
    } finally {
      try {
        await raf.close();
      } catch (_) {}
      try {
        await sink.close();
      } catch (_) {}
      if (!ok) {
        try {
          if (await File(blobPath).exists()) await File(blobPath).delete();
        } catch (_) {}
      }
    }

    String? thumb;
    final oldThumb = item.thumbPath;
    if (oldThumb != null) {
      final tf = File(oldThumb);
      if (await tf.exists()) {
        thumb = p.join(
          _thumbDir!,
          '${item.id ?? DateTime.now().microsecondsSinceEpoch}.jpg',
        );
        await tf.copy(thumb);
      }
    }

    await source.delete();
    return item.copyWith(path: blobPath, thumbPath: thumb, vaulted: true);
  }

  /// Streams a sealed blob back to [out], chunk by chunk.
  ///
  /// Supports the current `RVL2` chunked format and the original single-shot
  /// `RVL1` format so older vault entries keep opening.
  Future<void> _decryptToFile(File blob, File out) async {
    final encrypter = _encrypter;
    if (encrypter == null) throw Exception('Vault is not ready');
    final raf = await blob.open();
    final sink = out.openWrite();
    var ok = false;
    try {
      final magicBytes = await raf.read(4);
      final magic = magicBytes.length == 4
          ? String.fromCharCodes(magicBytes)
          : '';
      if (magic == 'RVL2') {
        while (true) {
          final header = await raf.read(4);
          if (header.isEmpty) break;
          if (header.length < 4) throw Exception('Truncated vault chunk');
          final len = ByteData.sublistView(header).getUint32(0);
          if (len < 28) throw Exception('Invalid vault chunk');
          final payload = await raf.read(len);
          if (payload.length != len) throw Exception('Truncated vault chunk');
          final iv = enc.IV(Uint8List.fromList(payload.sublist(0, 12)));
          final cipher = payload.sublist(12);
          sink.add(
            encrypter.decryptBytes(
              enc.Encrypted(Uint8List.fromList(cipher)),
              iv: iv,
            ),
          );
        }
      } else if (magic == 'RVL1') {
        final rest = await raf.read((await raf.length()) - 4);
        if (rest.length < 5) throw Exception('Not a vault blob (bad magic)');
        final ivLen = rest[0];
        final iv = enc.IV(Uint8List.fromList(rest.sublist(1, 1 + ivLen)));
        final cipher = rest.sublist(1 + ivLen);
        sink.add(
          encrypter.decryptBytes(
            enc.Encrypted(Uint8List.fromList(cipher)),
            iv: iv,
          ),
        );
      } else {
        throw Exception('Not a vault blob (bad magic)');
      }
      await sink.flush();
      ok = true;
    } finally {
      try {
        await raf.close();
      } catch (_) {}
      try {
        await sink.close();
      } catch (_) {}
      if (!ok) {
        try {
          if (await out.exists()) await out.delete();
        } catch (_) {}
      }
    }
  }

  Future<MediaItem> decryptFromVault(MediaItem item, String targetDir) async {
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
    await _decryptToFile(File(item.path), File(target));
    return item.copyWith(path: target, vaulted: false);
  }

  /// Decrypts a vault item to a throwaway file for playback.
  Future<File> openForPlayback(MediaItem item) async {
    final cache = Directory(
      p.join(Directory.systemTemp.path, 'redv_vault_cache'),
    );
    if (!await cache.exists()) await cache.create(recursive: true);
    final out = p.join(cache.path, p.basenameWithoutExtension(item.path));
    final existing = File(out);
    if (await existing.exists() && await existing.length() > 0) return existing;
    await _decryptToFile(File(item.path), existing);
    return existing;
  }

  Future<void> wipeCache() async {
    try {
      final cache = Directory(
        p.join(Directory.systemTemp.path, 'redv_vault_cache'),
      );
      if (await cache.exists()) await cache.delete(recursive: true);
    } catch (_) {}
  }
}
