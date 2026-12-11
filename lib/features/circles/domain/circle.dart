import 'package:characters/characters.dart';

import 'package:safecircle/core/utils/phone.dart';
import 'package:safecircle/l10n/l10n.dart';

class Person {
  Person({
    this.id,
    required this.name,
    this.countryCode = kDefaultCountry,
    this.digits = '',
    this.image,
    this.uid,
    this.email,
    this.smsConsent = false,
  });

  String? id;
  String name;
  String countryCode;
  String digits;

  String? image;

  String? uid;
  String? email;

  /// The person agreed to get SafeCircle texts at this number. The servers
  /// never text a number without it (carrier A2P opt-in rules).
  bool smsConsent;

  String get fullPhone =>
      digits.isEmpty ? countryByCode(countryCode).dial : formatPhone(countryCode, digits);

  String get firstName => name.trim().split(' ').first;

  Map<String, dynamic> toMap() => {
        'name': name,
        'countryCode': countryCode,
        'digits': digits,
        if (image != null) 'image': image,
        if (uid != null) 'uid': uid,
        if (email != null) 'email': email,
        'smsConsent': smsConsent,
      };

  factory Person.fromMap(Map<String, dynamic> m, {String? id}) => Person(
        id: id,
        name: (m['name'] ?? '') as String,
        countryCode: (m['countryCode'] ?? 'BR') as String,
        digits: (m['digits'] ?? '') as String,
        image: m['image'] as String?,
        uid: m['uid'] as String?,
        email: m['email'] as String?,
        smsConsent: m['smsConsent'] == true,
      );
}

/// Who sees my live location, trips and battery: everyone in the circles I
/// share with, and me. Circles in [paused] are left out, but someone who is
/// also in another circle I share with still sees me: sharing is with
/// people, so being in one shared circle is enough.
List<String> sharingViewers(Iterable<Circle> circles, Set<String> paused, String me) {
  final ids = <String>{me};
  for (final c in circles) {
    if (c.id != null && paused.contains(c.id)) continue;
    ids.addAll(c.memberIds);
  }
  return ids.toList()..sort();
}

class Circle {
  Circle({this.id, required this.name, List<Person>? members, this.ownerId, this.ownerName, this.ownerPhone, List<String>? memberIds})
      : members = members ?? [],
        memberIds = memberIds ?? [];

  String? id;
  String name;
  final List<Person> members;
  String? ownerId;
  String? ownerName;

  /// The owner's phone, as they entered it on their profile. The circle
  /// keeps it so its members can text the owner; their own numbers are
  /// already in [members].
  String? ownerPhone;

  final List<String> memberIds;

  List<Person> peopleSeenBy(String me, {String myEmail = ''}) {
    if (ownerId == null || ownerId == me) return members;
    final email = myEmail.toLowerCase();
    bool isMe(Person p) =>
        p.uid == me || (email.isNotEmpty && p.email?.toLowerCase() == email);
    return [
      _owner(),
      ...members.where((p) => !isMe(p)),
    ];
  }

  Person _owner() {
    final phone = ownerPhone ?? '';
    if (phone.isEmpty) return Person(name: ownerName ?? appL10n.circleOwner, uid: ownerId);
    final (country, digits) = parsePhone(phone);
    return Person(
        name: ownerName ?? appL10n.circleOwner, uid: ownerId, countryCode: country, digits: digits);
  }

  (String emoji, String text) get parts {
    final t = name.trim();
    if (t.isEmpty) return ('👥', t);
    final first = t.characters.first;
    final cp = first.runes.first;
    final isEmoji = cp >= 0x1F000 || (cp >= 0x2600 && cp <= 0x27BF) || (cp >= 0x2B00 && cp <= 0x2BFF);
    if (!isEmoji) return ('👥', t);
    return (first, t.substring(first.length).trim());
  }

  Map<String, dynamic> toMap() => {
        'name': name,
        'ownerId': ownerId,
        'ownerName': ownerName,
        if ((ownerPhone ?? '').isNotEmpty) 'ownerPhone': ownerPhone,
        'members': members.map((p) => p.toMap()).toList(),
        'memberIds': memberIds,
      };

  factory Circle.fromMap(Map<String, dynamic> m, {String? id}) => Circle(
        id: id,
        name: (m['name'] ?? '') as String,
        ownerId: m['ownerId'] as String?,
        ownerName: m['ownerName'] as String?,
        ownerPhone: m['ownerPhone'] as String?,
        members: _dedupe(((m['members'] ?? []) as List)
            .map((e) => Person.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList()),
        memberIds: ((m['memberIds'] ?? []) as List).cast<String>(),
      );

  static List<Person> _dedupe(List<Person> people) {
    final seen = <String>{};
    final out = <Person>[];
    for (final p in people) {
      final key = p.uid?.isNotEmpty == true
          ? 'u:${p.uid}'
          : p.email?.isNotEmpty == true
              ? 'e:${p.email!.toLowerCase()}'
              : 'n:${p.name.trim().toLowerCase()}|${p.digits}';
      if (seen.add(key)) out.add(p);
    }
    return out;
  }
}

/// Everyone in [circle] but [me], as [me] sees them, for texting the
/// circle. The circle doesn't store its owner's number, so anyone without
/// one here takes the number they have in another of [all] circles. A
/// person whose number is [myPhone] is left out too.
List<Person> othersInCircle(Circle circle, List<Circle> all,
    {required String me, String myEmail = '', String myPhone = ''}) {
  final email = myEmail.toLowerCase();
  final mine = myPhone.replaceAll(RegExp(r'\D'), '');
  bool isMyNumber(Person p) =>
      mine.isNotEmpty &&
      p.digits.isNotEmpty &&
      p.fullPhone.replaceAll(RegExp(r'\D'), '') == mine;
  Person withNumber(Person p) {
    if (p.digits.isNotEmpty || p.uid == null) return p;
    for (final c in all) {
      for (final m in c.members) {
        if (m.uid == p.uid && m.digits.isNotEmpty) {
          return Person(
              name: p.name, uid: p.uid, image: p.image ?? m.image,
              countryCode: m.countryCode, digits: m.digits);
        }
      }
    }
    return p;
  }

  return circle
      .peopleSeenBy(me, myEmail: myEmail)
      .where((p) => p.uid != me && (email.isEmpty || p.email?.toLowerCase() != email))
      .map(withNumber)
      .where((p) => !isMyNumber(p))
      .toList();
}
