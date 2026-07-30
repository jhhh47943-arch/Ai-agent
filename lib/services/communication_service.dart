import 'package:url_launcher/url_launcher.dart';
import 'package:android_intent_plus/android_intent.dart';
import 'package:android_intent_plus/flag.dart';
import 'contacts_service.dart';

class CommunicationService {
  final ContactsService _contactsService = ContactsService();

  /// Make a phone call. Uses Android Intent directly for reliability.
  Future<String> makeCall({String? contactName, String? phoneNumber}) async {
    String? number = phoneNumber;

    // If contact name given, look up the number
    if (contactName != null && number == null) {
      final contact = await _contactsService.findBestContact(contactName);
      if (contact == null) {
        // Try partial search
        final allMatches = await _contactsService.searchContacts(contactName);
        if (allMatches.isNotEmpty) {
          // Show matches to user
          final names = allMatches
              .where((c) => c.phones.isNotEmpty)
              .take(3)
              .map((c) => c.displayName)
              .join(', ');
          return 'Found similar contacts: $names. Please say the full name.';
        }
        return 'Could not find contact "$contactName". Please check the name and try again.';
      }
      number = contact['number'];
    }

    if (number == null || number.isEmpty) {
      return 'No phone number provided.';
    }

    // Clean the number
    number = number.replaceAll(RegExp(r'[\s\-\(\)\.]'), '');

    try {
      // Method 1: Try Android Intent directly (most reliable)
      try {
        final intent = AndroidIntent(
          action: 'android.intent.action.CALL',
          data: 'tel:$number',
          flags: [Flag.FLAG_ACTIVITY_NEW_TASK],
        );
        await intent.launch();
        return 'Calling ${contactName ?? number}...';
      } catch (_) {
        // Method 2: Fallback to url_launcher
        final uri = Uri(scheme: 'tel', path: number);
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri);
          return 'Calling ${contactName ?? number}...';
        }
      }
      
      return 'Cannot make calls on this device. Please check Phone permission.';
    } catch (e) {
      return 'Error making call: $e';
    }
  }

  /// Send an SMS. Can accept a name or number.
  Future<String> sendSms({
    String? contactName,
    String? phoneNumber,
    required String message,
  }) async {
    String? number = phoneNumber;

    if (contactName != null && number == null) {
      final contact = await _contactsService.findBestContact(contactName);
      if (contact == null) {
        return 'Could not find contact "$contactName".';
      }
      number = contact['number'];
    }

    if (number == null || number.isEmpty) {
      return 'No phone number provided.';
    }

    number = number.replaceAll(RegExp(r'[\s\-\(\)\.]'), '');

    try {
      final uri = Uri(
        scheme: 'sms',
        path: number,
        queryParameters: {'body': message},
      );
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
        return 'Opening SMS to $number${contactName != null ? ' ($contactName)' : ''} with message: "$message"';
      }
      return 'Cannot send SMS on this device.';
    } catch (e) {
      return 'Error sending SMS: $e';
    }
  }

  /// Send an email
  Future<String> sendEmail({
    required String to,
    String? subject,
    String? body,
  }) async {
    try {
      final uri = Uri(
        scheme: 'mailto',
        path: to,
        queryParameters: {
          if (subject != null) 'subject': subject,
          if (body != null) 'body': body,
        },
      );
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
        return 'Opening email to $to';
      }
      return 'Cannot send email on this device.';
    } catch (e) {
      return 'Error sending email: $e';
    }
  }
}
