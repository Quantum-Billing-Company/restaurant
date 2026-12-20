import 'package:url_launcher/url_launcher.dart';

import 'app_state.dart';

/// Quantum Billing, the bigger system from the same team, in the app's language.
String get billingUrl => app.lang == 'ar' ? 'https://www.quantum-billing.com/ar/' : 'https://www.quantum-billing.com/en';

Future<void> openBilling() => launchUrl(Uri.parse(billingUrl), mode: LaunchMode.externalApplication);
