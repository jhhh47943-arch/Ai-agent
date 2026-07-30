import 'package:flutter_contacts/flutter_contacts.dart';

class ContactsService {
  /// Search contacts by name. Returns formatted results with multiple matches.
  Future<List<Contact>> searchContacts(String query) async {
    if (!await FlutterContacts.requestPermission()) {
      return [];
    }

    final contacts = await FlutterContacts.getContacts(
      withProperties: true,
      withPhoto: false,
    );

    final lowerQuery = query.toLowerCase().trim();
    
    // First try exact match, then partial
    final exactMatches = contacts.where((c) =>
      c.displayName.toLowerCase() == lowerQuery
    ).toList();
    
    if (exactMatches.isNotEmpty) return exactMatches;

    return contacts.where((c) {
      return c.displayName.toLowerCase().contains(lowerQuery);
    }).toList();
  }

  /// Get phone number for a contact name. Tries multiple matches.
  Future<String?> getPhoneNumber(String contactName) async {
    final matches = await searchContacts(contactName);
    if (matches.isEmpty) return null;

    // Try first contact with a phone number
    for (final contact in matches) {
      if (contact.phones.isNotEmpty) {
        return _cleanNumber(contact.phones.first.number);
      }
    }
    return null;
  }

  /// Clean phone number - remove spaces, dashes, brackets
  String _cleanNumber(String number) {
    return number
        .replaceAll(RegExp(r'[\s\-\(\)\.]'), '')
        .trim();
  }

  /// Search and return best contact match with number
  Future<Map<String, String>?> findBestContact(String query) async {
    final contacts = await searchContacts(query);
    if (contacts.isEmpty) return null;

    for (final contact in contacts) {
      if (contact.phones.isNotEmpty) {
        return {
          'name': contact.displayName,
          'number': _cleanNumber(contact.phones.first.number),
        };
      }
    }
    return null;
  }

  /// Format contact search results as readable text
  Future<String> searchAndFormat(String query) async {
    final contacts = await searchContacts(query);

    if (contacts.isEmpty) {
      return 'No contacts found matching "$query".';
    }

    final buffer = StringBuffer('Found ${contacts.length} contact(s):\n');
    for (final contact in contacts.take(5)) {
      buffer.write('• ${contact.displayName}');
      if (contact.phones.isNotEmpty) {
        buffer.write(' - ${contact.phones.first.number}');
      }
      if (contact.emails.isNotEmpty) {
        buffer.write(' - ${contact.emails.first.address}');
      }
      buffer.writeln();
    }
    if (contacts.length > 5) {
      buffer.writeln('...and ${contacts.length - 5} more');
    }

    return buffer.toString();
  }

  /// Get all contacts for display
  Future<List<Map<String, String>>> getAllContacts() async {
    if (!await FlutterContacts.requestPermission()) return [];

    final contacts = await FlutterContacts.getContacts(
      withProperties: true,
      withPhoto: false,
    );

    return contacts
        .where((c) => c.phones.isNotEmpty)
        .map((c) => {
              'name': c.displayName,
              'number': _cleanNumber(c.phones.first.number),
            })
        .toList();
  }
}
