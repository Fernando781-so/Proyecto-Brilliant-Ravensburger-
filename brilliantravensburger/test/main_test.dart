import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:brilliantravensburger/audio_service.dart';
import 'package:brilliantravensburger/lobby_screen.dart';
import 'package:brilliantravensburger/main.dart' as app;
import 'package:brilliantravensburger/theme_service.dart';
import 'package:brilliantravensburger/user_preferences_service.dart';

void main() {
  setUp(() {
    ThemeService.instance.reiniciarEstadoParaPruebas();
    AudioService.instance.reiniciarEstadoParaPruebas();
  });

  testWidgets('main opens the illustrative welcome screen before sign-in', (
    tester,
  ) async {
    app.main();
    await tester.pumpAndSettle();

    expect(find.text('BRILLIANT'), findsOneWidget);
    expect(find.byKey(const ValueKey('welcome-background-image')), findsOneWidget);
    expect(find.byKey(const ValueKey('app-background-image')), findsNothing);
    expect(AudioService.instance.pistaMusicaActual, isNull);
    expect(find.byKey(const ValueKey('welcome-login-button')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('welcome-register-button')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('welcome-login-button')));
    await tester.pumpAndSettle();

    expect(find.text('Iniciar Sesión'), findsOneWidget);
    expect(find.text('INGRESAR'), findsOneWidget);
    expect(find.byKey(const ValueKey('app-background-image')), findsOneWidget);
    expect(AudioService.instance.pistaMusicaActual, isNull);
  });

  testWidgets('authentication screen switches to registration mode', (
    tester,
  ) async {
    app.main();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('welcome-login-button')));
    await tester.pumpAndSettle();

    expect(find.text('MODO ACCESO'), findsOneWidget);
    await tester.tap(find.text('¿No tienes cuenta? Regístrate'));
    await tester.pumpAndSettle();

    expect(find.text('Crear Cuenta'), findsOneWidget);
    expect(find.text('REGISTRO NUEVO'), findsOneWidget);
    expect(find.text('REGISTRARSE'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('auth-tab-login')));
    await tester.pumpAndSettle();
    expect(find.text('Iniciar Sesión'), findsOneWidget);
    expect(find.text('MODO ACCESO'), findsOneWidget);
  });

  testWidgets('password visibility can be toggled', (tester) async {
    app.main();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('welcome-login-button')));
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextField>(find.byType(TextField).last).obscureText,
      isTrue,
    );

    await tester.tap(find.byTooltip('Mostrar contraseña'));
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextField>(find.byType(TextField).last).obscureText,
      isFalse,
    );
    expect(find.byTooltip('Ocultar contraseña'), findsOneWidget);
  });

  testWidgets('permite cambiar el color del fondo entre blanco y negro', (
    tester,
  ) async {
    app.main();
    await tester.pumpAndSettle();

    expect(ThemeService.instance.esFondoOscuro, isFalse);
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.light,
    );

    await tester.tap(find.byKey(const ValueKey('audio-settings-button')));
    await tester.pumpAndSettle();

    expect(find.text('Color del fondo'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('fondo-negro-button')));
    await tester.pumpAndSettle();

    expect(ThemeService.instance.esFondoOscuro, isTrue);
    expect(ThemeService.instance.colorFondo, Colors.black);
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );

    await tester.tap(find.byKey(const ValueKey('fondo-blanco-button')));
    await tester.pumpAndSettle();

    expect(ThemeService.instance.esFondoOscuro, isFalse);
    expect(ThemeService.instance.colorFondo, Colors.white);
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.light,
    );
  });

  testWidgets('persiste y restaura preferencias de tema, música y sonidos', (
    tester,
  ) async {
    final memoria = <String, String>{};
    final prefs = UserPreferencesService.instance;
    prefs.configurarAlmacenamientoParaPruebas(
      reader: (key) async => memoria[key],
      writer: (key, value) async => memoria[key] = value,
    );
    addTearDown(prefs.limpiarAlmacenamientoParaPruebas);

    ThemeService.instance.establecerFondoOscuro(true);
    AudioService.instance.ajustarVolumenMusica(0.4);
    AudioService.instance.ajustarVolumenSonidos(0.6);
    AudioService.instance.alternarMusica(false);
    AudioService.instance.alternarSonidos(false);
    await tester.pump();

    // Simular reinicio de la aplicación
    ThemeService.instance.reiniciarEstadoParaPruebas();
    AudioService.instance.reiniciarEstadoParaPruebas();
    expect(ThemeService.instance.esFondoOscuro, isFalse);
    expect(AudioService.instance.musicaActiva, isTrue);

    await prefs.cargarPreferencias();
    expect(ThemeService.instance.esFondoOscuro, isTrue);
    expect(AudioService.instance.musicaActiva, isFalse);
    expect(AudioService.instance.sonidosActivos, isFalse);
    expect(AudioService.instance.volumenMusica, closeTo(0.4, 0.001));
    expect(AudioService.instance.volumenSonidos, closeTo(0.6, 0.001));
  });

  testWidgets('lobby creation mode only shows room configuration', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: LobbyScreen(token: 'token', username: 'Jugador'),
      ),
    );

    expect(find.text('Crear sala'), findsOneWidget);
    expect(find.text('Cantidad de jugadores'), findsOneWidget);
    expect(find.text('Código de sala'), findsNothing);
    expect(find.text('Jugar sin conexión'), findsNothing);
  });

  testWidgets('lobby join mode only shows room code entry', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: LobbyScreen(token: 'token', username: 'Jugador', joinMode: true),
      ),
    );

    expect(find.text('Unirse a sala'), findsOneWidget);
    expect(find.text('Código de sala'), findsOneWidget);
    expect(find.text('Cantidad de jugadores'), findsNothing);
    expect(find.text('Crear sala'), findsNothing);
  });

  testWidgets(
    'modo sin conexión abre el panel bloqueando botones online y permite jugar y salir al inicio',
    (tester) async {
      app.main();
      await tester.pumpAndSettle();

      final offlineEntryButton = find.byKey(
        const ValueKey('welcome-offline-button'),
      );
      expect(offlineEntryButton, findsOneWidget);

      await tester.ensureVisible(offlineEntryButton);
      await tester.tap(offlineEntryButton);
      await tester.pumpAndSettle();

      // Panel de Jugador en modo sin conexión con música de menú activa
      expect(find.text('Panel de Jugador'), findsOneWidget);
      expect(find.text('Modo sin conexión'), findsOneWidget);
      expect(AudioService.instance.pistaMusicaActual, AudioAssets.musicaMenu);
      expect(
        AudioService.sfxAudioContext.android.audioFocus,
        AndroidAudioFocus.none,
      );
      final iniciosMusicaAntesDeReglas =
          AudioService.instance.conteoIniciosMusica;

      // Opciones disponibles: botón de ajustes y Jugar sin conexión
      expect(find.byKey(const ValueKey('audio-settings-button')), findsOneWidget);
      final playButton = tester.widget<ElevatedButton>(
        find.byKey(const ValueKey('panel-offline-play-button')),
      );
      expect(playButton.onPressed, isNotNull);

      // Botones online bloqueados en modo sin conexión
      final createRoomButton = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('panel-create-room-button')),
      );
      final joinRoomButton = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('panel-join-room-button')),
      );
      final rulesButton = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('game-modes-info-button')),
      );
      expect(createRoomButton.onPressed, isNull);
      expect(joinRoomButton.onPressed, isNull);
      // Reglas y modos de juego habilitado en modo sin conexión
      expect(rulesButton.onPressed, isNotNull);

      // Abrir y cerrar reglas en modo sin conexión
      await tester.ensureVisible(
        find.byKey(const ValueKey('game-modes-info-button')),
      );
      await tester.tap(find.byKey(const ValueKey('game-modes-info-button')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('game-modes-info-dialog')),
        findsOneWidget,
      );
      expect(find.text('Reglas básicas'), findsOneWidget);
      // Abrir reglas no detiene ni reinicia la música del menú
      expect(AudioService.instance.pistaMusicaActual, AudioAssets.musicaMenu);
      expect(
        AudioService.instance.conteoIniciosMusica,
        iniciosMusicaAntesDeReglas,
      );
      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('game-modes-info-dialog')),
        findsNothing,
      );
      expect(AudioService.instance.pistaMusicaActual, AudioAssets.musicaMenu);

      // No muestra opciones de cuenta online y sí muestra "Salir"
      expect(find.text('Borrar mi cuenta'), findsNothing);
      expect(find.text('Cerrar sesión'), findsNothing);
      final exitFinder = find.byKey(const ValueKey('offline-exit-button'));
      expect(exitFinder, findsOneWidget);

      // Opciones funciona en modo sin conexión
      await tester.tap(find.byKey(const ValueKey('audio-settings-button')));
      await tester.pumpAndSettle();
      expect(find.text('Color del fondo'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('close-audio-settings-button')));
      await tester.pumpAndSettle();

      // Jugar sin conexión abre el selector de tablero individual
      await tester.tap(find.byKey(const ValueKey('panel-offline-play-button')));
      await tester.pumpAndSettle();
      expect(find.text('Elige un tablero'), findsOneWidget);

      // Volver al panel y presionar "Salir" regresa al inicio de la app
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.ensureVisible(exitFinder);
      await tester.tap(exitFinder);
      await tester.pumpAndSettle();

      expect(find.text('BRILLIANT'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('welcome-offline-button')),
        findsOneWidget,
      );
      expect(AudioService.instance.pistaMusicaActual, isNull);
    },
  );
}
