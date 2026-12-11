import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';

import 'package:safecircle/core/utils/phone.dart';

String hashPin(String uid, String pin) => sha256.convert(utf8.encode('$uid:$pin')).toString();

String lookupHash(String value) => sha256.convert(utf8.encode('sc:$value')).toString();

String emailHash(String email) => lookupHash(email.trim().toLowerCase());

String phoneHash(String rawPhone) => lookupHash(phoneE164FromDisplay(rawPhone));

/// 3: hashes moved from users/{uid} to server-written lookups/{hash}.
const kLookupVersion = 3;

/// The account that owns an email or phone hash, from lookups/{hash}, which
/// only the server writes. Null when there is none.
Future<String?> lookupUid(FirebaseFirestore db, String hash) async {
  final doc = await db.collection('lookups').doc(hash).get();
  final uid = doc.data()?['uid'];
  return uid is String && uid.isNotEmpty ? uid : null;
}
