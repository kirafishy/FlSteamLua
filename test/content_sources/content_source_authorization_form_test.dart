import 'dart:async';

import 'package:fl_steam_lua/features/content_sources/content_source_authorization.dart';
import 'package:fl_steam_lua/features/content_sources/content_source_authorization_form.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Authorization extends ContentSourceAuthorization {
  bool isAuthorized = false;
  DateTime? expiry;
  int verificationRequests = 0;
  int signOutRequests = 0;
  final submittedCodes = <String>[];
  Completer<ContentSourceVerification>? pendingVerification;
  Completer<void>? pendingAuthorization;
  Object? authorizationError;
  ContentSourceVerification verification = ContentSourceVerification(
    link: Uri.parse('https://verification.example.test/current'),
    description: 'Get the current verification code.',
  );

  @override
  bool get authorized => isAuthorized;

  @override
  DateTime? get expiresAt => expiry;

  @override
  Future<ContentSourceVerification> fetchVerification() async {
    verificationRequests++;
    final pending = pendingVerification;
    if (pending != null) return pending.future;
    return verification;
  }

  @override
  Future<void> authorize(String code) async {
    submittedCodes.add(code);
    await pendingAuthorization?.future;
    final error = authorizationError;
    if (error != null) throw error;
    isAuthorized = true;
    notifyListeners();
  }

  @override
  Future<void> signOut() async {
    signOutRequests++;
    isAuthorized = false;
    expiry = null;
    notifyListeners();
  }
}

void main() {
  final texts = localizationsFor('en');
  late _Authorization authorization;

  setUp(() => authorization = _Authorization());
  tearDown(() => authorization.dispose());

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> mount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ui.buildAppTheme(),
        builder: (_, child) => ui.StatusManager(child: child!),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => ui.showFormSheet<void>(
                context: context,
                builder: (_) => ContentSourceAuthorizationForm(
                  name: 'Example content source',
                  authorization: authorization,
                ),
              ),
              child: const Text('Configure source'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Configure source'));
    await settle(tester);
  }

  Finder codeField() => find.descendant(
    of: find.byKey(const ValueKey('source-verification-code')),
    matching: find.byType(TextFormField),
  );

  TextButton authorizeButton(WidgetTester tester) => tester.widget<TextButton>(
    find.widgetWithText(TextButton, texts.authorize),
  );

  void expectSharedError(WidgetTester tester) {
    expect(find.text(texts.operationFailedDetails), findsOneWidget);
    expect(find.text(texts.details), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ui.FormPage),
        matching: find.text(texts.operationFailedDetails),
      ),
      findsNothing,
    );
    expect(tester.widget<ui.FormPage>(find.byType(ui.FormPage)).error, isNull);
    for (final field in tester.widgetList<TextField>(find.byType(TextField))) {
      expect(field.decoration?.errorText, isNull);
    }
  }

  testWidgets('loads the QR link and refreshes it through the form action', (
    tester,
  ) async {
    final first = Completer<ContentSourceVerification>();
    authorization.pendingVerification = first;
    await mount(tester);
    expect(authorization.verificationRequests, 1);
    expect(find.byType(ui.CommonCircleLoading), findsOneWidget);
    expect(find.byType(ui.QrCodeView), findsNothing);
    expect(authorizeButton(tester).onPressed, isNull);

    first.complete(authorization.verification);
    await settle(tester);
    final qr = tester.widget<ui.QrCodeView>(
      find.byKey(const ValueKey('source-verification-qr')),
    );
    expect(qr.data, authorization.verification.link.toString());
    expect(find.text(authorization.verification.description), findsOneWidget);
    expect(find.text(texts.sourceOpenVerification), findsOneWidget);
    expect(find.byType(ui.FormRowTextField), findsOneWidget);
    expect(authorizeButton(tester).onPressed, isNull);

    final refreshed = Completer<ContentSourceVerification>();
    authorization.pendingVerification = refreshed;
    await tester.tap(find.byTooltip(texts.sourceRefreshVerification));
    await settle(tester);
    expect(authorization.verificationRequests, 2);
    expect(find.byType(ui.QrCodeView), findsNothing);
    refreshed.complete(
      ContentSourceVerification(
        link: Uri.parse('https://verification.example.test/refreshed'),
      ),
    );
    await settle(tester);
    expect(
      tester.widget<ui.QrCodeView>(find.byType(ui.QrCodeView)).data,
      'https://verification.example.test/refreshed',
    );
    expect(find.text(texts.sourceVerificationHint), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('submits the entered code once and closes with shared success', (
    tester,
  ) async {
    authorization.pendingAuthorization = Completer<void>();
    await mount(tester);
    await tester.enterText(codeField(), '   ');
    await tester.pump();
    expect(authorizeButton(tester).onPressed, isNull);

    await tester.enterText(codeField(), '246810');
    await tester.pump();
    expect(authorizeButton(tester).onPressed, isNotNull);
    await tester.tap(find.text(texts.authorize));
    await settle(tester);
    expect(authorization.submittedCodes, ['246810']);
    expect(tester.widget<ui.FormPage>(find.byType(ui.FormPage)).saving, isTrue);
    expect(
      tester
          .widget<ui.FormRowTextField>(find.byType(ui.FormRowTextField))
          .enabled,
      isFalse,
    );

    authorization.pendingAuthorization!.complete();
    await settle(tester);
    expect(authorization.authorized, isTrue);
    expect(find.byType(ContentSourceAuthorizationForm), findsNothing);
    expect(find.text(texts.sourceAuthorizationSucceeded), findsOneWidget);
    expect(find.text('Configure source'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'authorization errors use shared feedback and preserve the code',
    (tester) async {
      authorization.authorizationError = StateError(
        'fixture authorization denied',
      );
      await mount(tester);
      await tester.enterText(codeField(), '246810');
      await tester.pump();
      await tester.tap(find.text(texts.authorize));
      await settle(tester);

      expect(authorization.submittedCodes, ['246810']);
      expect(authorization.authorized, isFalse);
      expect(find.byType(ContentSourceAuthorizationForm), findsOneWidget);
      expectSharedError(tester);
      expect(find.textContaining('fixture authorization denied'), findsNothing);
      expect(
        tester.widget<TextFormField>(codeField()).controller!.text,
        '246810',
      );
      expect(authorizeButton(tester).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('verification failures expose retry and recover the QR link', (
    tester,
  ) async {
    final pending = Completer<ContentSourceVerification>();
    authorization.pendingVerification = pending;
    await mount(tester);
    pending.completeError(StateError('fixture verification unavailable'));
    await settle(tester);
    expectSharedError(tester);
    expect(
      find.textContaining('fixture verification unavailable'),
      findsNothing,
    );
    expect(find.text(texts.sourceVerificationUnavailable), findsOneWidget);
    expect(find.byType(ui.NullStatus), findsOneWidget);
    expect(find.byType(ui.QrCodeView), findsNothing);
    expect(authorizeButton(tester).onPressed, isNull);

    authorization.pendingVerification = null;
    await tester.tap(find.text(texts.retry));
    await settle(tester);
    expect(authorization.verificationRequests, 2);
    expect(find.byType(ui.QrCodeView), findsOneWidget);
    expect(find.text(texts.sourceVerificationUnavailable), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'shows authorization expiry and updates the same form on sign out',
    (tester) async {
      authorization
        ..isAuthorized = true
        ..expiry = DateTime(2030, 2, 3, 4, 5);
      await mount(tester);
      final original = tester.element(
        find.byType(ContentSourceAuthorizationForm),
      );
      expect(find.text(texts.sourceAuthorized), findsOneWidget);
      expect(
        find.text(texts.sourceAuthorizationExpiresAt('2030-02-03 04:05')),
        findsOneWidget,
      );
      await tester.tap(find.text(texts.signOut));
      await settle(tester);

      expect(authorization.signOutRequests, 1);
      expect(authorization.authorized, isFalse);
      expect(find.text(texts.sourceAuthorizationRequired), findsOneWidget);
      expect(find.text(texts.signOut), findsNothing);
      expect(
        find.text(texts.sourceAuthorizationExpiresAt('2030-02-03 04:05')),
        findsNothing,
      );
      expect(
        identical(
          tester.element(find.byType(ContentSourceAuthorizationForm)),
          original,
        ),
        isTrue,
      );
      expect(find.byType(ui.QrCodeView), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
