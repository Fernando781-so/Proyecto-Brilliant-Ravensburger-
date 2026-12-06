import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'app_background.dart';
import 'audio_service.dart';
import 'brilliantravensburger.dart';
import 'multiplayer_service.dart';
import 'reglas_tablero_guide.dart';
import 'room_chat_widget.dart';
import 'tablero_preview.dart';

class JuegoScreen extends StatefulWidget {
  final Tablero tablero;
  final int? tableroSeleccionado;
  final MultiplayerService? multiplayer;
  final bool contraReloj;

  const JuegoScreen({
    super.key,
    required this.tablero,
    this.tableroSeleccionado,
    this.multiplayer,
    this.contraReloj = false,
  });

  @override
  State<JuegoScreen> createState() => _JuegoScreenState();
}

enum _GameSidePanel { instructions, players }

class _FloatingZonePopup {
  const _FloatingZonePopup({
    required this.id,
    required this.zoneIndex,
    required this.points,
    required this.relX,
    required this.relY,
  });

  final int id;
  final int zoneIndex;
  final int points;
  final double relX;
  final double relY;
}

class _JuegoScreenState extends State<JuegoScreen>
    with TickerProviderStateMixin {
  int dado1 = 1;
  int dado2 = 1;
  int anclaSeleccionada = 1;
  int turno = 1;
  bool partidaFinalizada = false;
  bool _esperandoDadosCompartidos = false;
  bool _dialogoFinalMostrado = false;
  bool _dialogoSalidaMostrado = false;
  bool _salidaConfirmada = false;
  int _ultimoTurnoCompartido = 0;
  int? _zonaResaltada;
  String? _nombreCapturadorZonaResaltada;
  List<int>? _casillaJugada;
  _GameSidePanel? _openSidePanel;
  String? _tableroObservadoPlayerId;
  Offset? _posicionVentanaObservador;
  int? _punteroArrastreObservador;
  Offset? _inicioArrastreObservador;
  bool _arrastrandoVentanaObservador = false;
  final Set<String> _avisosZonasCapturadas = {};
  final Set<int> _zonasCompletadasLocal = {};
  final Set<int> _zonasBrillando = {};
  final List<_FloatingZonePopup> _popupsZonas = [];
  final List<Timer> _feedbackTimers = [];
  int _nextPopupId = 0;
  bool _mostrarChatEnPanelJugadores = false;
  String? _ultimoMensajeRapidoMostradoId;
  MultiplayerChatMessage? _mensajeRapidoActivo;
  Timer? _quickMessageTimer;
  Timer? _turnTimer;
  int _segundosRestantesTurno = duracionTurnoContraReloj.inSeconds;

  bool get _contraRelojActivo =>
      widget.contraReloj || (widget.multiplayer?.room?.timeTrial == true);

  final Random _random = Random();
  late final AnimationController _drawerController;
  late final AnimationController _diceRollController;
  late final Animation<Offset> _leftDrawerPosition;
  late final Animation<Offset> _rightDrawerPosition;

  @override
  void initState() {
    super.initState();
    _drawerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    )..addStatusListener(_onDrawerAnimationStatus);
    _diceRollController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    final curve = CurvedAnimation(
      parent: _drawerController,
      curve: Curves.easeOutCubic,
    );
    _leftDrawerPosition = Tween<Offset>(
      begin: const Offset(-1, 0),
      end: Offset.zero,
    ).animate(curve);
    _rightDrawerPosition = Tween<Offset>(
      begin: const Offset(1, 0),
      end: Offset.zero,
    ).animate(curve);

    for (var i = 0; i < widget.tablero.zonas.length; i++) {
      if (widget.tablero.zonas[i].esValida(widget.tablero)) {
        _zonasCompletadasLocal.add(i);
      }
    }

    final service = widget.multiplayer;
    unawaited(
      AudioService.instance.reproducirMusicaPartida(
        clasificatoria: service?.room?.ranked == true,
      ),
    );
    if (service != null) {
      service.addListener(_onMultiplayerUpdate);
      final game = service.game;
      if (game != null) {
        _avisosZonasCapturadas.addAll(_idsReclamos(game.zoneClaims));
        dado1 = game.dice[0];
        dado2 = game.dice[1];
        turno = game.turn;
        _ultimoTurnoCompartido = game.turn;
        _esperandoDadosCompartidos =
            game.completedPlayerIds.contains(service.playerId) ||
            service.myBoardIsComplete;
        if (service.room?.status == 'finished') {
          partidaFinalizada = true;
          _dialogoFinalMostrado = true;
          unawaited(AudioService.instance.reproducirFinPartida());
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _mostrarResultadoMultijugador();
          });
        } else {
          _animarGiroDados();
          _animarGiroDados();
    unawaited(AudioService.instance.reproducirDado());
          if (_contraRelojActivo) {
            _reiniciarTemporizadorTurno();
          }
        }
      }
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.tablero.estaCompleto) {
        _finalizarPartida();
      } else {
        _lanzarDadosAutomatico();
      }
    });
  }

  void _reiniciarTemporizadorTurno() {
    _turnTimer?.cancel();
    if (!_contraRelojActivo || partidaFinalizada) return;
    _segundosRestantesTurno = duracionTurnoContraReloj.inSeconds;
    _turnTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || partidaFinalizada) {
        timer.cancel();
        return;
      }
      if (_segundosRestantesTurno <= 1) {
        timer.cancel();
        setState(() => _segundosRestantesTurno = 0);
        _alVencerTiempoTurno();
      } else {
        setState(() => _segundosRestantesTurno--);
      }
    });
  }

  void _detenerTemporizadorTurno() {
    _turnTimer?.cancel();
    _turnTimer = null;
  }

  void _alVencerTiempoTurno() {
    if (!mounted || partidaFinalizada) return;
    final service = widget.multiplayer;

    // Si el jugador ya jugó y confirmó su turno y solo espera a los demás,
    // conserva su número colocado intacto sin perderlo.
    if (service != null &&
        (_esperandoDadosCompartidos ||
            service.myTurnIsComplete ||
            service.myBoardIsComplete)) {
      return;
    }

    // Si ya colocó un número después del ancla pero no presionó "Avanzar Turno",
    // se acepta automáticamente esa jugada; si no colocó nada, pierde el turno y avanza.
    _siguienteTurno();
  }

  int get numeroAncla => anclaSeleccionada == 1 ? dado1 : dado2;
  int get numeroColocar => anclaSeleccionada == 1 ? dado2 : dado1;
  bool get _requiereConfirmarSalida =>
      widget.multiplayer?.room?.status == 'playing' && !_salidaConfirmada;

  void _solicitarSalida() {
    unawaited(AudioService.instance.reproducirBack());
    unawaited(_confirmarSalida());
  }

  Future<void> _confirmarSalida() async {
    if (!_requiereConfirmarSalida || _dialogoSalidaMostrado) return;
    _dialogoSalidaMostrado = true;

    final salir = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('¿Salir de la partida?'),
        content: const Text(
          'Tienes 5 minutos para volver a conectarte. Si no regresas en ese plazo, quedarás fuera; el último jugador que permanezca conectado será el ganador.',
        ),
        actions: [
          TextButton(
            onPressed: () {
              unawaited(AudioService.instance.reproducirSelect());
              Navigator.of(dialogContext).pop(false);
            },
            child: const Text('Seguir jugando'),
          ),
          ElevatedButton(
            onPressed: () {
              unawaited(AudioService.instance.reproducirBack());
              Navigator.of(dialogContext).pop(true);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            child: const Text('Salir de todos modos'),
          ),
        ],
      ),
    );

    _dialogoSalidaMostrado = false;
    if (!mounted || salir != true) return;

    final service = widget.multiplayer;
    if (service != null) {
      try {
        await service.leaveRoom();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _salidaConfirmada = true;
      _openSidePanel = null;
      _tableroObservadoPlayerId = null;
    });
    _drawerController.reset();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  List<List<int>> get posicionesValidas {
    if (_casillaJugada != null ||
        _esperandoDadosCompartidos ||
        widget.multiplayer?.canPlay == false ||
        widget.multiplayer?.myTurnIsComplete == true ||
        widget.multiplayer?.myBoardIsComplete == true) {
      return [];
    }
    return obtenerPosicionesValidas(widget.tablero, numeroAncla, numeroColocar);
  }

  void _animarGiroDados() {
    if (!mounted) return;
    _diceRollController.forward(from: 0.0);
  }

  void _mostrarFeedbackZonaCompletada(int zoneIndex, int puntosGanados) {
    if (!mounted ||
        zoneIndex < 0 ||
        zoneIndex >= widget.tablero.zonas.length ||
        puntosGanados <= 0) {
      return;
    }
    final posiciones = widget.tablero.zonas[zoneIndex].posiciones;
    if (posiciones.isEmpty) return;

    var sumRow = 0.0;
    var sumCol = 0.0;
    for (final pos in posiciones) {
      sumRow += pos[0];
      sumCol += pos[1];
    }
    final relX = ((sumCol / posiciones.length) + 0.5) / 7.0;
    final relY = ((sumRow / posiciones.length) + 0.5) / 7.0;
    final popup = _FloatingZonePopup(
      id: ++_nextPopupId,
      zoneIndex: zoneIndex,
      points: puntosGanados,
      relX: relX.clamp(0.14, 0.86),
      relY: relY.clamp(0.14, 0.86),
    );

    setState(() {
      _zonasBrillando.add(zoneIndex);
      _popupsZonas.add(popup);
    });

    final glowTimer = Timer(const Duration(milliseconds: 900), () {
      if (!mounted) return;
      setState(() => _zonasBrillando.remove(zoneIndex));
    });
    final popupTimer = Timer(const Duration(milliseconds: 1150), () {
      if (!mounted) return;
      setState(() => _popupsZonas.removeWhere((item) => item.id == popup.id));
    });
    _feedbackTimers.addAll([glowTimer, popupTimer]);
  }

  @override
  void dispose() {
    _detenerTemporizadorTurno();
    _quickMessageTimer?.cancel();
    for (final timer in _feedbackTimers) {
      timer.cancel();
    }
    _feedbackTimers.clear();
    unawaited(AudioService.instance.reproducirMusicaMenu());
    final service = widget.multiplayer;
    if (service != null) {
      service.removeListener(_onMultiplayerUpdate);
      service.dispose();
    }
    _diceRollController.dispose();
    _drawerController.dispose();
    super.dispose();
  }

  void _toggleSidePanel(_GameSidePanel panel) {
    if (_openSidePanel == panel) {
      unawaited(AudioService.instance.reproducirBack());
      _closeSidePanel();
      return;
    }

    unawaited(AudioService.instance.reproducirSelect());
    setState(() => _openSidePanel = panel);
    _drawerController.forward();
  }

  void _closeSidePanel() {
    if (_openSidePanel != null) {
      _drawerController.reverse();
    }
  }

  void _alternarTableroObservado(String targetPlayerId) {
    if (_tableroObservadoPlayerId == targetPlayerId) {
      unawaited(AudioService.instance.reproducirBack());
      setState(() => _tableroObservadoPlayerId = null);
      return;
    }
    unawaited(AudioService.instance.reproducirSelect());
    setState(() => _tableroObservadoPlayerId = targetPlayerId);
  }

  void _cerrarTableroObservado() {
    if (_tableroObservadoPlayerId == null) return;
    unawaited(AudioService.instance.reproducirBack());
    setState(() => _tableroObservadoPlayerId = null);
  }

  void _onDrawerAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed &&
        _openSidePanel != null &&
        mounted) {
      setState(() => _openSidePanel = null);
    }
  }

  Widget _buildDrawerPanel({
    required bool isLeft,
    required String title,
    required Widget content,
  }) {
    final radius = Radius.circular(18);
    return Material(
      color: Theme.of(context).colorScheme.surface,
      elevation: 16,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.only(
        topLeft: isLeft ? Radius.zero : radius,
        bottomLeft: isLeft ? Radius.zero : radius,
        topRight: isLeft ? radius : Radius.zero,
        bottomRight: isLeft ? radius : Radius.zero,
      ),
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.only(
            left: isLeft ? 40 : 0,
            right: isLeft ? 0 : 40,
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Cerrar panel',
                      onPressed: _closeSidePanel,
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(child: content),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDrawerTab({
    required bool isLeft,
    required String label,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    final radius = BorderRadius.horizontal(
      left: isLeft ? Radius.zero : const Radius.circular(12),
      right: isLeft ? const Radius.circular(12) : Radius.zero,
    );
    final color = isActive ? Colors.blue.shade700 : Colors.blue.shade50;
    final foregroundColor = isActive ? Colors.white : Colors.blue.shade900;

    return Material(
      color: color,
      elevation: 6,
      borderRadius: radius,
      child: InkWell(
        key: ValueKey(
          isLeft ? 'drawer-tab-players' : 'drawer-tab-instructions',
        ),
        borderRadius: radius,
        onTap: onTap,
        child: SizedBox(
          width: 40,
          height: 48,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              Tooltip(
                message: label,
                child: Icon(
                  isLeft ? Icons.groups_outlined : Icons.menu_book_outlined,
                  size: 22,
                  color: foregroundColor,
                ),
              ),
              if (isLeft && (widget.multiplayer?.unreadChatCount ?? 0) > 0)
                Positioned(
                  top: -6,
                  right: -6,
                  child: UnreadChatBadge(
                    count: widget.multiplayer!.unreadChatCount,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInstructionsDrawer() {
    final boardId =
        widget.multiplayer?.room?.boardId ?? widget.tableroSeleccionado ?? 1;
    return _buildDrawerPanel(
      isLeft: false,
      title: 'Instrucciones',
      content: ListView(
        key: const ValueKey('instructions-drawer-list'),
        padding: const EdgeInsets.all(12),
        children: [
          Text(
            'Cómo jugar',
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (partidaFinalizada)
                    const Text(
                      'La partida terminó. Revisa los tableros y puntajes.',
                    )
                  else ...[
                    Text(
                      'Ancla: $numeroAncla  ·  Número a colocar: $numeroColocar',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Elige una casilla iluminada que toque ortogonalmente el dado ancla. Toca una casilla para consultar su regla.',
                    ),
                    _buildPlacementGuide(),
                  ],
                ],
              ),
            ),
          ),
          ReglasTableroGuide(
            boardId: boardId,
            selectedZone: _zonaResaltada,
            onZoneSelected: (index) {
              setState(() {
                _zonaResaltada = _zonaResaltada == index ? null : index;
                _nombreCapturadorZonaResaltada = null;
              });
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _buildPlayersDrawer() {
    final service = widget.multiplayer;
    return _buildDrawerPanel(
      isLeft: true,
      title: 'Jugadores conectados',
      content: service == null
          ? const Center(child: Text('La partida no es multijugador.'))
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('players-drawer-tab-players'),
                          onPressed: () {
                            unawaited(AudioService.instance.reproducirSelect());
                            setState(() => _mostrarChatEnPanelJugadores = false);
                          },
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 10,
                            ),
                            backgroundColor: !_mostrarChatEnPanelJugadores
                                ? Colors.blue.shade700
                                : null,
                            foregroundColor: !_mostrarChatEnPanelJugadores
                                ? Colors.white
                                : null,
                          ),
                          icon: const Icon(Icons.groups_outlined, size: 17),
                          label: const Text(
                            'Jugadores',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('players-drawer-tab-chat'),
                          onPressed: () {
                            unawaited(AudioService.instance.reproducirSelect());
                            setState(() => _mostrarChatEnPanelJugadores = true);
                          },
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 10,
                            ),
                            backgroundColor: _mostrarChatEnPanelJugadores
                                ? Colors.blue.shade700
                                : null,
                            foregroundColor: _mostrarChatEnPanelJugadores
                                ? Colors.white
                                : null,
                          ),
                          icon: const Icon(Icons.chat_bubble_outline, size: 17),
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text('Chat'),
                                if (!_mostrarChatEnPanelJugadores &&
                                    service.unreadChatCount > 0) ...[
                                  const SizedBox(width: 6),
                                  UnreadChatBadge(
                                    count: service.unreadChatCount,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _mostrarChatEnPanelJugadores
                      ? Padding(
                          padding: const EdgeInsets.all(12),
                          child: RoomChatPanel(service: service, compact: true),
                        )
                      : ListView(
                          padding: const EdgeInsets.all(12),
                          children: [_buildMatchInfoDropdown(service)],
                        ),
                ),
              ],
            ),
    );
  }

  void _onMultiplayerUpdate() {
    final service = widget.multiplayer;
    final game = service?.game;
    if (!mounted || service == null || game == null) return;

    final nuevosReclamos = <MapEntry<int, Map<String, dynamic>>>[];
    for (final entry in game.zoneClaims.entries) {
      for (final claim in entry.value) {
        if (_avisosZonasCapturadas.add(_idReclamo(entry.key, claim))) {
          nuevosReclamos.add(MapEntry(entry.key, claim));
        }
      }
    }

    final quickMsg = service.latestQuickMessage;
    if (quickMsg != null &&
        quickMsg.id.isNotEmpty &&
        quickMsg.id != _ultimoMensajeRapidoMostradoId) {
      _ultimoMensajeRapidoMostradoId = quickMsg.id;
      _quickMessageTimer?.cancel();
      _mensajeRapidoActivo = quickMsg;
      _quickMessageTimer = Timer(const Duration(seconds: 3), () {
        if (!mounted) return;
        setState(() => _mensajeRapidoActivo = null);
      });
    }

    final nuevoTurno = game.turn != _ultimoTurnoCompartido;
    setState(() {
      turno = game.turn;
      dado1 = game.dice[0];
      dado2 = game.dice[1];
      partidaFinalizada = service.room?.status == 'finished';
      if (nuevoTurno) {
        _ultimoTurnoCompartido = game.turn;
        _casillaJugada = null;
        _esperandoDadosCompartidos = false;
        anclaSeleccionada =
            obtenerPosicionesValidas(widget.tablero, dado1, dado2).isNotEmpty
            ? 1
            : obtenerPosicionesValidas(widget.tablero, dado2, dado1).isNotEmpty
            ? 2
            : 1;
      } else if (service.myTurnIsComplete || service.myBoardIsComplete) {
        _esperandoDadosCompartidos = true;
      }
    });

    if (nuevosReclamos.isNotEmpty) {
      final capturoPropio = nuevosReclamos.any(
        (reclamo) => '${reclamo.value['playerId'] ?? ''}' == service.playerId,
      );
      final capturoOtro = nuevosReclamos.any(
        (reclamo) => '${reclamo.value['playerId'] ?? ''}' != service.playerId,
      );
      if (capturoOtro) {
        unawaited(AudioService.instance.reproducirZonaOtroJugador());
      }
      if (capturoPropio) {
        unawaited(AudioService.instance.reproducirZonaPropia());
      }
    }

    for (final reclamo in nuevosReclamos) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;

        final playerId = '${reclamo.value['playerId'] ?? ''}';
        var username = reclamo.value['username']?.toString();
        if (username == null) {
          for (final player
              in service.room?.players ?? const <MultiplayerPlayer>[]) {
            if (player.id == playerId) {
              username = player.username;
              break;
            }
          }
        }
        final zoneIndex = reclamo.key;
        final zoneName =
            zoneIndex >= 0 && zoneIndex < widget.tablero.zonas.length
            ? _nombreRegion(widget.tablero.zonas[zoneIndex].region)
            : 'zona';
        final points =
            (reclamo.value['points'] as num?)?.toInt() ??
            (reclamo.value['score'] as num?)?.toInt() ??
            0;
        if (playerId == service.playerId) {
          _mostrarFeedbackZonaCompletada(zoneIndex, points);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${username ?? 'Un jugador'} capturó la Zona ${zoneIndex + 1} '
              '($zoneName) y obtuvo +$points pts.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      });
    }

    if (partidaFinalizada && !_dialogoFinalMostrado) {
      _detenerTemporizadorTurno();
      _dialogoFinalMostrado = true;
      unawaited(AudioService.instance.reproducirFinPartida());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _mostrarResultadoMultijugador();
      });
    } else if (nuevoTurno && !partidaFinalizada) {
      if (_contraRelojActivo) {
        _reiniciarTemporizadorTurno();
      }
      _animarGiroDados();
      _animarGiroDados();
    unawaited(AudioService.instance.reproducirDado());
      if (!hayMovimientosPosibles(widget.tablero, dado1, dado2)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _mostrarAvisoSinMovimientos();
        });
      }
    }
  }

  Set<String> _idsReclamos(Map<int, List<Map<String, dynamic>>> zoneClaims) {
    return {
      for (final entry in zoneClaims.entries)
        for (final claim in entry.value) _idReclamo(entry.key, claim),
    };
  }

  String _idReclamo(int zoneIndex, Map<String, dynamic> claim) {
    final playerId = claim['playerId'] ?? claim['username'] ?? 'unknown';
    return '$zoneIndex:$playerId';
  }

  void _mostrarResultadoMultijugador() {
    final service = widget.multiplayer!;
    final room = service.room!;
    MultiplayerPlayer? winner;
    for (final player in room.players) {
      if (player.id == service.game?.winnerId) {
        winner = player;
        break;
      }
    }
    final ranking = [...room.players]
      ..sort((left, right) => right.score.compareTo(left.score));
    final effectiveWinner = winner ?? (ranking.isNotEmpty ? ranking.first : null);

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('¡Partida finalizada!'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (room.ranked) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.amber.shade100,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Modo Clasificatoria (Ranked)',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Colors.amber.shade900,
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            Text(
              winner == null
                  ? 'Ganador: ${ranking.first.username}'
                  : 'Ganador: ${winner.username}',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
            const SizedBox(height: 8),
            for (final player in ranking) ...[
              Text('${player.username}: ${player.score} pts'),
              if (room.ranked)
                Builder(
                  builder: (context) {
                    final fallbackResults = calcularResultadosEloMultijugador(
                      room.players,
                      winnerId: effectiveWinner?.id,
                    );
                    final fallback = fallbackResults[player.id];
                    final delta = player.rankedDelta ?? fallback?.delta ?? 0;
                    final compensacion =
                        player.rankedCompensation ?? fallback?.compensacion;
                    final totalElo = player.rankedDelta != null
                        ? player.rankedPoints
                        : aplicarCambioPuntosRanked(
                            misPuntosRanked: player.rankedPoints,
                            cambio: delta,
                          );
                    final deltaLabel = delta > 0 ? '+$delta' : '$delta';
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Clasificatoria: $deltaLabel pts → ${obtenerNivelRanked(totalElo)} ($totalElo pts)',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: delta > 0
                                  ? Colors.green.shade800
                                  : delta < 0
                                  ? Colors.red.shade700
                                  : Colors.blueGrey.shade700,
                            ),
                          ),
                          if (compensacion != null)
                            Text(
                              '⚡ $compensacion',
                              key: ValueKey('ranked-compensation-${player.id}'),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: Colors.amber.shade800,
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
            ],
          ],
        ),
        actions: [
          TextButton.icon(
            key: const ValueKey('endgame-chat-button'),
            onPressed: () => mostrarChatSalaDialog(context, service: service),
            icon: const Icon(Icons.chat_bubble_outline, size: 18),
            label: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Chat'),
                if (service.unreadChatCount > 0) ...[
                  const SizedBox(width: 6),
                  UnreadChatBadge(count: service.unreadChatCount),
                ],
              ],
            ),
          ),
          TextButton(
            onPressed: () {
              unawaited(AudioService.instance.reproducirBack());
              Navigator.of(dialogContext).pop();
            },
            child: const Text('Volver al tablero'),
          ),
          ElevatedButton(
            onPressed: () {
              unawaited(AudioService.instance.reproducirSelect());
              _mostrarTablerosMultijugador(service);
            },
            child: const Text('Ver tableros'),
          ),
        ],
      ),
    );
  }

  void _mostrarTablerosMultijugador(MultiplayerService service) {
    final boards = <String, List<int>>{};
    for (final player in service.room?.players ?? const <MultiplayerPlayer>[]) {
      final board = player.board;
      if (board != null && board.length == 49) {
        boards[player.id] = board;
      }
    }
    for (final entry
        in service.game?.playerBoards.entries ??
            const <MapEntry<String, List<int>>>[]) {
      if (entry.value.length == 49) boards[entry.key] = entry.value;
    }
    final ownBoard = service.myBoard;
    if (service.playerId != null && ownBoard?.length == 49) {
      boards[service.playerId!] = ownBoard!;
    }
    final players = service.room?.players ?? const <MultiplayerPlayer>[];
    final boardId = service.room?.boardId ?? widget.tableroSeleccionado ?? 1;

    showDialog<void>(
      context: context,
      builder: (dialogContext) => _FinalBoardsDialog(
        boardId: boardId,
        players: players,
        boards: boards,
      ),
    );
  }

  void _lanzarDadosAutomatico() {
    if (partidaFinalizada || widget.tablero.estaCompleto) {
      _finalizarPartida();
      return;
    }

    _animarGiroDados();
    unawaited(AudioService.instance.reproducirDado());
    if (_contraRelojActivo) {
      _reiniciarTemporizadorTurno();
    }
    int d1 = _random.nextInt(6) + 1;
    int d2 = _random.nextInt(6) + 1;

    bool posible = hayMovimientosPosibles(widget.tablero, d1, d2);

    setState(() {
      dado1 = d1;
      dado2 = d2;

      if (obtenerPosicionesValidas(widget.tablero, d1, d2).isNotEmpty) {
        anclaSeleccionada = 1;
      } else if (obtenerPosicionesValidas(widget.tablero, d2, d1).isNotEmpty) {
        anclaSeleccionada = 2;
      } else {
        anclaSeleccionada = 1;
      }
    });

    if (!posible) {
      _mostrarAvisoSinMovimientos();
    }
  }

  void _mostrarAvisoSinMovimientos() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 28),
            SizedBox(width: 8),
            Expanded(child: Text('Sin movimientos')),
          ],
        ),
        content: Text(
          'Los dados de la mesa son [$dado1] y [$dado2]. No hay ninguna casilla válida disponible como ancla en este turno.\n\nSe pasará automáticamente al siguiente turno.',
        ),
        actions: [
          ElevatedButton(
            onPressed: () {
              unawaited(AudioService.instance.reproducirSelect());
              Navigator.of(context).pop();
              _siguienteTurno();
            },
            child: const Text('Entendido'),
          ),
        ],
      ),
    );
  }

  void _confirmarSaltarTurno() {
    unawaited(AudioService.instance.reproducirSelect());
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.help_outline, color: Colors.blue, size: 28),
            SizedBox(width: 8),
            Expanded(child: Text('¿Saltar turno?')),
          ],
        ),
        content: const Text(
          '¿Estás seguro de que deseas saltar tu turno? Perderás la oportunidad de colocar un número en este turno.',
        ),
        actions: [
          TextButton(
            onPressed: () {
              unawaited(AudioService.instance.reproducirBack());
              Navigator.of(context).pop();
            },
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orange.shade700,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              unawaited(AudioService.instance.reproducirSelect());
              Navigator.of(context).pop();
              _siguienteTurno();
            },
            child: const Text('Sí, saltar turno'),
          ),
        ],
      ),
    );
  }

  void _siguienteTurno() {
    if (partidaFinalizada) return;

    final service = widget.multiplayer;
    if (service != null) {
      if (!service.canPlay) return;
      unawaited(AudioService.instance.reproducirSelect());
      _enviarTurnoMultijugador(service);
      return;
    }

    var capturoZonaLocal = false;
    final zonasNuevasLocal = <int>[];
    for (var i = 0; i < widget.tablero.zonas.length; i++) {
      if (widget.tablero.zonas[i].esValida(widget.tablero) &&
          _zonasCompletadasLocal.add(i)) {
        capturoZonaLocal = true;
        zonasNuevasLocal.add(i);
      }
    }
    if (capturoZonaLocal) {
      unawaited(AudioService.instance.reproducirZonaPropia());
      for (final zIdx in zonasNuevasLocal) {
        final ptsZona = widget.tablero.zonas[zIdx].bolsaPuntos.isNotEmpty
            ? widget.tablero.zonas[zIdx].bolsaPuntos.first
            : 0;
        _mostrarFeedbackZonaCompletada(zIdx, ptsZona);
      }
    }

    if (widget.tablero.estaCompleto) {
      _finalizarPartida();
      return;
    }

    setState(() {
      _casillaJugada = null;
      turno++;
    });
    _lanzarDadosAutomatico();
  }

  Future<void> _enviarTurnoMultijugador(MultiplayerService service) async {
    if (!service.canPlay ||
        _esperandoDadosCompartidos ||
        service.myTurnIsComplete) {
      return;
    }

    final claimedZones = <int>[];
    final zoneClaims = service.game?.zoneClaims ?? const {};
    for (var index = 0; index < widget.tablero.zonas.length; index++) {
      final zone = widget.tablero.zonas[index];
      final priorClaims = zoneClaims[index] ?? const [];
      final alreadyClaimed = priorClaims.any(
        (claim) => '${claim['playerId']}' == service.playerId,
      );
      if (!alreadyClaimed && zone.esValida(widget.tablero)) {
        claimedZones.add(index);
      }
    }

    setState(() => _esperandoDadosCompartidos = true);
    try {
      await service.completeTurn(
        board: widget.tablero.celdas.expand((row) => row).toList(),
        completedZones: claimedZones,
        finished: widget.tablero.estaCompleto,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _esperandoDadosCompartidos = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No se pudo enviar el turno: $error'),
          backgroundColor: Colors.red.shade700,
        ),
      );
    }
  }

  void _deshacerJugada() {
    final casilla = _casillaJugada;
    if (casilla == null ||
        partidaFinalizada ||
        widget.multiplayer?.canPlay == false ||
        _esperandoDadosCompartidos ||
        widget.multiplayer?.myTurnIsComplete == true ||
        widget.multiplayer?.myBoardIsComplete == true) {
      return;
    }

    unawaited(AudioService.instance.reproducirDeshacerNumero());
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    setState(() {
      widget.tablero.celdas[casilla[0]][casilla[1]] = 0;
      _casillaJugada = null;
    });
  }

  void _finalizarPartida() {
    if (partidaFinalizada || !widget.tablero.estaCompleto) return;

    _detenerTemporizadorTurno();
    unawaited(AudioService.instance.reproducirFinPartida());
    setState(() {
      partidaFinalizada = true;
    });

    _mostrarDialogoResultadoIndividual();
  }

  void _mostrarDialogoResultadoIndividual() {
    final puntajeTotal = widget.tablero.calcularPuntajeTotal();
    final resumenPuntos = widget.tablero.obtenerResumenPuntos();

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.emoji_events, color: Colors.amber, size: 28),
            SizedBox(width: 8),
            Expanded(child: Text('¡Partida finalizada!')),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Puntaje total: $puntajeTotal pts',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            for (final region in Region.values.where(resumenPuntos.containsKey))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  '${_nombreRegion(region)}: ${resumenPuntos[region] ?? 0} pts',
                ),
              ),
          ],
        ),
        actions: [
          ElevatedButton(
            onPressed: () {
              unawaited(AudioService.instance.reproducirSelect());
              Navigator.of(dialogContext).pop();
            },
            child: const Text('Ver tablero'),
          ),
        ],
      ),
    );
  }

  String _nombreRegion(Region region) {
    switch (region) {
      case Region.amarillo:
        return 'Amarillo';
      case Region.verde:
        return 'Verde';
      case Region.azul:
        return 'Azul';
      case Region.lila:
        return 'Lila';
      case Region.rojo:
        return 'Rojo';
      case Region.blanco:
        return 'Blanco';
      case Region.naranja:
        return 'Naranja';
    }
  }

  String _simboloRegion(Region region) {
    switch (region) {
      case Region.amarillo:
        return '🟡';
      case Region.verde:
        return '🟢';
      case Region.azul:
        return '🔵';
      case Region.lila:
        return '🟣';
      case Region.rojo:
        return '🔴';
      case Region.blanco:
        return '⚪';
      case Region.naranja:
        return '🟠';
    }
  }

  String _nombreZonaRegla(Zona zona) {
    if (zona.region == Region.naranja) {
      if (zona.valorMinimo == 4 && zona.valorMaximo == 6) {
        return 'Anaranjado superior';
      }
      if (zona.valorMinimo == 1 && zona.valorMaximo == 3) {
        return 'Anaranjado inferior';
      }
    }
    return _nombreRegion(zona.region);
  }

  String _descripcionRegla(Zona zona) {
    switch (zona.region) {
      case Region.amarillo:
        return 'Todos los números de la zona deben ser diferentes.';
      case Region.verde:
        return 'Se puede colocar cualquier número.';
      case Region.azul:
      case Region.blanco:
        return 'Todos los números de la zona deben ser iguales.';
      case Region.lila:
        return 'La zona debe contener exactamente dos números distintos.';
      case Region.rojo:
        return 'No se puede repetir ningún número.';
      case Region.naranja:
        if (zona.valorMinimo != null && zona.valorMaximo != null) {
          return 'Solo se permiten números del ${zona.valorMinimo} al ${zona.valorMaximo}.';
        }
        return 'Esta zona no tiene un rango de números definido.';
    }
  }

  Widget _buildPlacementGuide() {
    final service = widget.multiplayer;
    final message = _casillaJugada != null
        ? 'Número $numeroColocar colocado. Confirma para avanzar o deshaz la jugada.'
        : service != null &&
              (_esperandoDadosCompartidos ||
                  service.myTurnIsComplete ||
                  service.myBoardIsComplete)
        ? 'Tu jugada está registrada. Espera a que los demás jugadores terminen.'
        : service != null && !service.canPlay
        ? 'Sincronizando la partida. Tus números y puntos se conservan.'
        : posicionesValidas.isEmpty
        ? 'No hay casillas válidas para el número $numeroColocar. Puedes saltar el turno.'
        : 'Coloca $numeroColocar en una casilla iluminada junto al ancla $numeroAncla. Toca una casilla para ver su regla.';

    final esOscuro = Theme.of(context).brightness == Brightness.dark;
    return Container(
      key: const ValueKey('placement-guide'),
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: esOscuro ? const Color(0xFF4A3210) : Colors.amber.shade50,
        border: Border.all(
          color: esOscuro ? Colors.amber.shade300 : Colors.amber.shade400,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: esOscuro ? Colors.amber.shade100 : Colors.black87,
        ),
      ),
    );
  }

  String _rankLabel(int index) {
    switch (index) {
      case 0:
        return '1.er lugar';
      case 1:
        return '2.º lugar';
      case 2:
        return '3.er lugar';
      default:
        return '${index + 1}.º lugar';
    }
  }

  Color _rankColor(int index) {
    switch (index) {
      case 0:
        return Colors.amber.shade100;
      case 1:
        return Colors.blueGrey.shade100;
      case 2:
        return Colors.brown.shade100;
      default:
        return Colors.blueGrey.shade50;
    }
  }

  Widget _buildMatchInfoDropdown(MultiplayerService service) {
    final room = service.room;
    if (room == null) return const SizedBox.shrink();

    final players = room.players.where((player) => player.connected).toList()
      ..sort((left, right) {
        final scoreComparison = right.score.compareTo(left.score);
        return scoreComparison != 0
            ? scoreComparison
            : left.username.compareTo(right.username);
      });
    final claimsByZone = service.game?.zoneClaims ?? const {};
    final claimedZones =
        claimsByZone.entries
            .where(
              (entry) =>
                  entry.value.isNotEmpty &&
                  entry.key >= 0 &&
                  entry.key < widget.tablero.zonas.length,
            )
            .toList()
          ..sort((left, right) => left.key.compareTo(right.key));

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: ExpansionTile(
        initiallyExpanded: true,
        tilePadding: const EdgeInsets.symmetric(horizontal: 12),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        visualDensity: VisualDensity.compact,
        leading: const Icon(Icons.leaderboard_outlined),
        title: const Text('Jugadores conectados y zonas capturadas'),
        subtitle: Text(
          '${players.length} conectados · ${claimedZones.length} zonas · Meta: ${room.targetPoints} pts',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Puntaje de jugadores conectados',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  if (players.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: Text('No hay jugadores conectados.'),
                    )
                  else
                    for (var index = 0; index < players.length; index++)
                      ListTile(
                        key: ValueKey('connected-player-${players[index].id}'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          radius: 16,
                          backgroundColor: _rankColor(index),
                          child: Text('${index + 1}'),
                        ),
                        title: Text(
                          players[index].username,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(_rankLabel(index)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${players[index].score} pts',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (players[index].id != service.playerId) ...[
                              const SizedBox(width: 4),
                              IconButton(
                                key: ValueKey(
                                  'view-player-board-${players[index].id}',
                                ),
                                tooltip:
                                    _tableroObservadoPlayerId ==
                                        players[index].id
                                    ? 'Cerrar tablero de ${players[index].username}'
                                    : 'Ver tablero de ${players[index].username}',
                                visualDensity: VisualDensity.compact,
                                constraints: const BoxConstraints(
                                  minWidth: 34,
                                  minHeight: 34,
                                ),
                                padding: EdgeInsets.zero,
                                icon: Icon(
                                  _tableroObservadoPlayerId == players[index].id
                                      ? Icons.visibility
                                      : Icons.visibility_outlined,
                                  size: 20,
                                  color:
                                      _tableroObservadoPlayerId ==
                                          players[index].id
                                      ? Colors.blue.shade700
                                      : null,
                                ),
                                onPressed: () =>
                                    _alternarTableroObservado(players[index].id),
                              ),
                            ],
                          ],
                        ),
                      ),
                  const Divider(height: 20),
                  Text(
                    'Zonas capturadas (${claimedZones.length})',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  if (claimedZones.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text('Todavía no se ha capturado ninguna zona.'),
                    )
                  else
                    for (final entry in claimedZones) ...[
                      const SizedBox(height: 8),
                      Builder(
                        builder: (context) {
                          final esSeleccionada =
                              _zonaResaltada == entry.key &&
                              _nombreCapturadorZonaResaltada != null;
                          final capturadores = entry.value
                              .map((c) => '${c['username'] ?? 'Jugador'}')
                              .join(', ');
                          final esOscuro =
                              Theme.of(context).brightness == Brightness.dark;
                          return Material(
                            color: esSeleccionada
                                ? (esOscuro
                                      ? Colors.deepPurple.shade900.withValues(
                                          alpha: 0.45,
                                        )
                                      : Colors.deepPurple.shade50)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(10),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              key: ValueKey('captured-zone-item-${entry.key}'),
                              onTap: () {
                                unawaited(
                                  AudioService.instance.reproducirSelect(),
                                );
                                setState(() {
                                  if (_zonaResaltada == entry.key &&
                                      _nombreCapturadorZonaResaltada != null) {
                                    _zonaResaltada = null;
                                    _nombreCapturadorZonaResaltada = null;
                                  } else {
                                    _zonaResaltada = entry.key;
                                    _nombreCapturadorZonaResaltada =
                                        capturadores;
                                  }
                                });
                                _closeSidePanel();
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: esSeleccionada
                                        ? Colors.deepPurple
                                        : (esOscuro
                                              ? Colors.white12
                                              : Colors.black12),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            'Zona ${entry.key + 1} · ${_nombreRegion(widget.tablero.zonas[entry.key].region)}',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        Icon(
                                          Icons.my_location_rounded,
                                          size: 16,
                                          color: esSeleccionada
                                              ? Colors.deepPurple
                                              : (esOscuro
                                                    ? Colors.white60
                                                    : Colors.blueGrey),
                                        ),
                                      ],
                                    ),
                                    for (
                                      var claimIndex = 0;
                                      claimIndex < entry.value.length;
                                      claimIndex++
                                    )
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 2,
                                        ),
                                        child: Row(
                                          children: [
                                            SizedBox(
                                              width: 42,
                                              child: Text(
                                                claimIndex == 0
                                                    ? '1.º'
                                                    : claimIndex == 1
                                                    ? '2.º'
                                                    : '3.º+',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                            Expanded(
                                              child: Text(
                                                '${entry.value[claimIndex]['username'] ?? 'Jugador'}',
                                              ),
                                            ),
                                            Text(
                                              '+${((entry.value[claimIndex]['points'] ?? entry.value[claimIndex]['score']) as num?)?.toInt() ?? 0} pts',
                                              style: const TextStyle(
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _mensajeCasilla(int fila, int columna, bool esValida) {
    if (esValida) {
      final zone = widget.tablero.zonas.firstWhere(
        (candidate) => candidate.posiciones.any(
          (position) => position[0] == fila && position[1] == columna,
        ),
      );
      return 'Puedes colocar el número $numeroColocar aquí. '
          '${_simboloRegion(zone.region)} ${_nombreZonaRegla(zone)}: '
          '${_descripcionRegla(zone)}';
    }

    final valorActual = widget.tablero.celdas[fila][columna];
    if (valorActual != 0) {
      return 'No puedes colocar el número $numeroColocar aquí porque la casilla ya contiene el número $valorActual.';
    }

    final esAdyacenteAlAncla =
        [
          [fila - 1, columna],
          [fila + 1, columna],
          [fila, columna - 1],
          [fila, columna + 1],
        ].any(
          (posicion) =>
              posicion[0] >= 0 &&
              posicion[0] < 7 &&
              posicion[1] >= 0 &&
              posicion[1] < 7 &&
              widget.tablero.celdas[posicion[0]][posicion[1]] == numeroAncla,
        );
    if (!esAdyacenteAlAncla) {
      return 'No puedes colocar el número $numeroColocar aquí porque la casilla no está junto al ancla $numeroAncla.';
    }

    Zona? zonaActual;
    for (final zona in widget.tablero.zonas) {
      if (zona.posiciones.any(
        (posicion) => posicion[0] == fila && posicion[1] == columna,
      )) {
        zonaActual = zona;
        break;
      }
    }
    if (zonaActual == null) {
      return 'No puedes colocar el número $numeroColocar aquí porque la casilla no pertenece a una región válida.';
    }

    final valoresExistentes = zonaActual.posiciones
        .where((posicion) => posicion[0] != fila || posicion[1] != columna)
        .map((posicion) => widget.tablero.celdas[posicion[0]][posicion[1]])
        .where((valor) => valor != 0)
        .toList();

    switch (zonaActual.region) {
      case Region.azul:
        return 'No puedes colocar el número $numeroColocar aquí porque la región azul requiere números iguales${valoresExistentes.isEmpty ? '' : ' (ya hay ${valoresExistentes.join(', ')}).'}';
      case Region.lila:
        return 'No puedes colocar el número $numeroColocar aquí porque la región lila permite como máximo dos números distintos.';
      case Region.rojo:
        return 'No puedes colocar el número $numeroColocar aquí porque la región roja no permite repetir números.';
      case Region.blanco:
        return 'No puedes colocar el número $numeroColocar aquí porque la región blanca requiere números iguales${valoresExistentes.isEmpty ? '' : ' (ya hay ${valoresExistentes.join(', ')}).'}';
      case Region.naranja:
        if (zonaActual.valorMinimo != null && zonaActual.valorMaximo != null) {
          return 'No puedes colocar el número $numeroColocar aquí porque la región naranja solo permite números del ${zonaActual.valorMinimo} al ${zonaActual.valorMaximo}.';
        }
        return 'No puedes colocar el número $numeroColocar aquí porque la región naranja no tiene un rango válido.';
      case Region.amarillo:
        return 'No puedes colocar el número $numeroColocar aquí porque la región amarilla ya tiene el máximo de casillas permitidas.';
      case Region.verde:
        return 'No puedes colocar el número $numeroColocar aquí porque la regla de la región verde no permite esta jugada.';
    }
  }

  // Al seleccionar una casilla del tablero
  void _alTocarCasilla(int fila, int columna) {
    if (partidaFinalizada ||
        _casillaJugada != null ||
        widget.multiplayer?.canPlay == false) {
      return;
    }

    bool esValida = posicionesValidas.any(
      (p) => p[0] == fila && p[1] == columna,
    );

    if (!esValida) return;

    unawaited(AudioService.instance.reproducirColocarNumero());
    setState(() {
      widget.tablero.celdas[fila][columna] = numeroColocar;
      _casillaJugada = [fila, columna];
    });
  }

  Region _obtenerRegionCasilla(int fila, int columna) {
    for (var zona in widget.tablero.zonas) {
      if (zona.posiciones.any((p) => p[0] == fila && p[1] == columna)) {
        return zona.region;
      }
    }
    return Region.verde;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      canPop:
          !_requiereConfirmarSalida &&
          _openSidePanel == null &&
          _tableroObservadoPlayerId == null,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          unawaited(AudioService.instance.reproducirBack());
          unawaited(AudioService.instance.reproducirMusicaMenu());
        } else {
          if (_tableroObservadoPlayerId != null) {
            _cerrarTableroObservado();
          } else if (_openSidePanel != null) {
            _closeSidePanel();
          } else if (_requiereConfirmarSalida) {
            _solicitarSalida();
          }
        }
      },
      child: _buildGameScaffold(),
    );
  }

  Widget _buildSpectatorBoardOverlay(
    MultiplayerService service,
    BoxConstraints areaConstraints,
  ) {
    final targetId = _tableroObservadoPlayerId;
    if (targetId == null) return const SizedBox.shrink();

    final otrosJugadores = (service.room?.players ?? const <MultiplayerPlayer>[])
        .where((player) => player.id != service.playerId)
        .toList();

    MultiplayerPlayer? targetPlayer;
    for (final player in otrosJugadores) {
      if (player.id == targetId) {
        targetPlayer = player;
        break;
      }
    }
    if (targetPlayer == null) return const SizedBox.shrink();

    final currentIndex = otrosJugadores.indexWhere((p) => p.id == targetId);
    final puedeCambiarJugador = otrosJugadores.length > 1;
    final liveValues = service.boardForPlayer(targetId);
    final displayValues = liveValues ?? List<int>.filled(49, 0);
    final boardId = service.room?.boardId ?? widget.tableroSeleccionado ?? 1;
    final esOscuro = Theme.of(context).brightness == Brightness.dark;
    final areaWidth = areaConstraints.maxWidth;
    final areaHeight = areaConstraints.maxHeight;
    final cardWidth = min(areaWidth - 24.0, 268.0);
    final previewSize = cardWidth - 24.0;
    final estimatedCardHeight = previewSize + (liveValues == null ? 92.0 : 72.0);
    final maxLeft = max(8.0, areaWidth - cardWidth - 8.0);
    final maxTop = max(8.0, areaHeight - estimatedCardHeight - 8.0);
    final defaultPos = Offset(maxLeft, 10.0);
    final currentPos = Offset(
      (_posicionVentanaObservador?.dx ?? defaultPos.dx).clamp(8.0, maxLeft),
      (_posicionVentanaObservador?.dy ?? defaultPos.dy).clamp(8.0, maxTop),
    );

    void cambiarAlJugadorPorOffset(int delta) {
      if (!puedeCambiarJugador || currentIndex < 0) return;
      final nextIndex =
          (currentIndex + delta + otrosJugadores.length) %
          otrosJugadores.length;
      unawaited(AudioService.instance.reproducirSelect());
      setState(() {
        _tableroObservadoPlayerId = otrosJugadores[nextIndex].id;
      });
    }

    return Positioned(
      left: currentPos.dx,
      top: currentPos.dy,
      child: Listener(
        key: const ValueKey('spectator-board-drag-listener'),
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          if (_punteroArrastreObservador == null) {
            _punteroArrastreObservador = event.pointer;
            _inicioArrastreObservador = event.position;
            _arrastrandoVentanaObservador = false;
          }
        },
        onPointerMove: (event) {
          if (event.pointer != _punteroArrastreObservador) return;
          if (!_arrastrandoVentanaObservador) {
            final start = _inicioArrastreObservador;
            if (start == null || (event.position - start).distance < 2.0) {
              return;
            }
            _arrastrandoVentanaObservador = true;
          }
          final base = _posicionVentanaObservador ?? currentPos;
          setState(() {
            _posicionVentanaObservador = Offset(
              (base.dx + event.delta.dx).clamp(8.0, maxLeft),
              (base.dy + event.delta.dy).clamp(8.0, maxTop),
            );
          });
        },
        onPointerUp: (event) {
          if (event.pointer == _punteroArrastreObservador) {
            _punteroArrastreObservador = null;
            _inicioArrastreObservador = null;
            _arrastrandoVentanaObservador = false;
          }
        },
        onPointerCancel: (event) {
          if (event.pointer == _punteroArrastreObservador) {
            _punteroArrastreObservador = null;
            _inicioArrastreObservador = null;
            _arrastrandoVentanaObservador = false;
          }
        },
        child: SizedBox(
          width: cardWidth,
          child: Material(
            key: const ValueKey('spectator-board-card'),
            elevation: 12,
            borderRadius: BorderRadius.circular(16),
            color: esOscuro
                ? const Color(0xF51D232E)
                : Colors.white.withValues(alpha: 0.97),
            child: Container(
              key: ValueKey('spectator-board-player-$targetId'),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: esOscuro
                      ? Colors.lightBlue.shade300.withValues(alpha: 0.55)
                      : Colors.blue.shade400,
                  width: 1.5,
                ),
              ),
              padding: const EdgeInsets.fromLTRB(10, 8, 8, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MouseRegion(
                    key: const ValueKey('spectator-board-drag-handle'),
                    cursor: SystemMouseCursors.grab,
                    child: Row(
                      children: [
                        Icon(
                          Icons.drag_indicator_rounded,
                          size: 18,
                          color: esOscuro
                              ? Colors.white54
                              : Colors.blueGrey.shade400,
                        ),
                        const SizedBox(width: 2),
                        Expanded(
                          child: puedeCambiarJugador
                              ? PopupMenuButton<String>(
                                  key: const ValueKey(
                                    'spectator-player-selector',
                                  ),
                                  tooltip: 'Cambiar jugador a visualizar',
                                  padding: EdgeInsets.zero,
                                  onSelected: (selectedId) {
                                    unawaited(
                                      AudioService.instance.reproducirSelect(),
                                    );
                                    setState(() {
                                      _tableroObservadoPlayerId = selectedId;
                                    });
                                  },
                                  itemBuilder: (context) => [
                                    for (final player in otrosJugadores)
                                      PopupMenuItem<String>(
                                        key: ValueKey(
                                          'spectator-menu-player-${player.id}',
                                        ),
                                        value: player.id,
                                        child: Row(
                                          children: [
                                            Icon(
                                              player.id == targetId
                                                  ? Icons.visibility
                                                  : Icons.person_outline,
                                              size: 18,
                                              color: player.id == targetId
                                                  ? Colors.blue.shade700
                                                  : null,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                player.username,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontWeight:
                                                      player.id == targetId
                                                      ? FontWeight.bold
                                                      : FontWeight.normal,
                                                ),
                                              ),
                                            ),
                                            Text(
                                              '${player.score} pts',
                                              style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              targetPlayer.username,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 13.5,
                                              ),
                                            ),
                                          ),
                                          const Icon(
                                            Icons.arrow_drop_down_rounded,
                                            size: 18,
                                          ),
                                        ],
                                      ),
                                      Text(
                                        '${targetPlayer.score} pts · En vivo',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: esOscuro
                                              ? Colors.white70
                                              : Colors.blueGrey.shade700,
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      targetPlayer.username,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                    Text(
                                      '${targetPlayer.score} pts · En vivo',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: esOscuro
                                            ? Colors.white70
                                            : Colors.blueGrey.shade700,
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                        if (puedeCambiarJugador) ...[
                          IconButton(
                            key: const ValueKey('spectator-prev-player-button'),
                            tooltip: 'Jugador anterior',
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 28,
                              minHeight: 28,
                            ),
                            onPressed: () => cambiarAlJugadorPorOffset(-1),
                            icon: const Icon(Icons.chevron_left, size: 19),
                          ),
                          IconButton(
                            key: const ValueKey('spectator-next-player-button'),
                            tooltip: 'Siguiente jugador',
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 28,
                              minHeight: 28,
                            ),
                            onPressed: () => cambiarAlJugadorPorOffset(1),
                            icon: const Icon(Icons.chevron_right, size: 19),
                          ),
                        ],
                        IconButton(
                          key: const ValueKey('close-spectator-board-button'),
                          tooltip: 'Cerrar vista de tablero',
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 30,
                            minHeight: 30,
                          ),
                          onPressed: _cerrarTableroObservado,
                          icon: const Icon(Icons.close, size: 19),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: AbsorbPointer(
                      child: SizedBox.square(
                        dimension: previewSize,
                        child: _PlayerBoardPreview(
                          key: ValueKey('live-player-board-$targetId'),
                          boardId: boardId,
                          values: displayValues,
                          height: previewSize,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  ),
                  if (liveValues == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'Esperando jugadas del jugador...',
                        style: TextStyle(
                          fontSize: 11,
                          fontStyle: FontStyle.italic,
                          color: esOscuro ? Colors.white60 : Colors.black54,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGameScaffold() {
    final puntaje =
        widget.multiplayer?.myScore ?? widget.tablero.calcularPuntajeTotal();
    final service = widget.multiplayer;
    final esperandoConexion = service != null && !service.canPlay;
    final esperandoJugadores =
        _esperandoDadosCompartidos ||
        service?.myTurnIsComplete == true ||
        service?.myBoardIsComplete == true;

    return Scaffold(
      appBar: AppBar(
        leading: Tooltip(
          message: 'Salir de la partida',
          child: BackButton(
            key: const ValueKey('game-exit-button'),
            onPressed: () {
              if (_requiereConfirmarSalida) {
                _solicitarSalida();
              } else {
                unawaited(AudioService.instance.reproducirBack());
                unawaited(AudioService.instance.reproducirMusicaMenu());
                if (_openSidePanel != null ||
                    _tableroObservadoPlayerId != null) {
                  setState(() {
                    _openSidePanel = null;
                    _tableroObservadoPlayerId = null;
                  });
                  _drawerController.reset();
                }
                Navigator.of(context).pop();
              }
            },
          ),
        ),
        title: Text(
          partidaFinalizada
              ? 'Partida finalizada'
              : widget.tableroSeleccionado == null
              ? 'Brilliant - Turno $turno'
              : 'Brilliant - Tablero ${widget.tableroSeleccionado} - Turno $turno',
        ),
        centerTitle: true,
        actions: [
          if (_contraRelojActivo && !partidaFinalizada)
            Padding(
              padding: const EdgeInsets.only(right: 4.0),
              child: Center(
                child: Container(
                  key: const ValueKey('turn-timer-badge'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: _segundosRestantesTurno <= 20
                        ? Colors.red.shade100
                        : Colors.deepOrange.shade100,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '⏱ ${formatearTiempoContraReloj(_segundosRestantesTurno)}',
                    style: TextStyle(
                      color: _segundosRestantesTurno <= 20
                          ? Colors.red.shade900
                          : Colors.deepOrange.shade900,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 4.0),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.amber.shade100,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '🏆 $puntaje pts',
                  style: TextStyle(
                    color: Colors.amber.shade900,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ),
          const AudioSettingsButton(),
        ],
      ),
      body: AppBackground(
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, areaConstraints) => Stack(
              clipBehavior: Clip.none,
              children: [
            Column(
              children: [
                if (esperandoConexion)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.orange.shade50,
                      border: Border.all(color: Colors.orange.shade300),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          service.isConnected ? Icons.sync : Icons.wifi_off,
                          color: Colors.orange.shade900,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            service.lastError == null
                                ? service.isConnected
                                      ? 'Conexión recuperada. Sincronizando la partida; tus puntos y turnos se conservan.'
                                      : 'Sin conexión. Reconectando; tus puntos y turnos se conservan.'
                                : 'No se pudo sincronizar la partida: ${service.lastError}',
                            style: TextStyle(
                              color: Colors.orange.shade900,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (service.lastError != null)
                          TextButton.icon(
                            onPressed: service.isConnected
                                ? service.retryRoomRestore
                                : null,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Reintentar'),
                          ),
                      ],
                    ),
                  ),
                const SizedBox(height: 8),
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 16),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.blue.shade50,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.blue.shade200),
                  ),
                  child: Column(
                    children: [
                      Text(
                        widget.multiplayer == null
                            ? '🎲 Dados de la mesa (Lanzamiento Automático):'
                            : '🎲 Dados compartidos:',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Toca un dado o usa el botón para elegir el ANCLA:',
                        style: TextStyle(fontSize: 12, color: Colors.black54),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _buildDadoWidget(
                            valor: dado1,
                            esAncla: anclaSeleccionada == 1,
                            onTap: () {
                              if (service?.canPlay != false &&
                                  _casillaJugada == null) {
                                unawaited(
                                  AudioService.instance.reproducirSelect(),
                                );
                                setState(() => anclaSeleccionada = 1);
                              }
                            },
                          ),
                          Flexible(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              child: ElevatedButton(
                                key: const ValueKey('swap-anchor-button'),
                                onPressed:
                                    service?.canPlay == false ||
                                        _casillaJugada != null
                                    ? null
                                    : () {
                                        unawaited(
                                          AudioService.instance
                                              .reproducirSelect(),
                                        );
                                        setState(() {
                                          anclaSeleccionada =
                                              anclaSeleccionada == 1 ? 2 : 1;
                                        });
                                      },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.blue.shade700,
                                  foregroundColor: Colors.white,
                                  disabledBackgroundColor:
                                      Colors.blueGrey.shade100,
                                  disabledForegroundColor:
                                      Colors.blueGrey.shade500,
                                  elevation: 3,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    side: BorderSide(
                                      color: Colors.blue.shade900.withValues(
                                        alpha: 0.35,
                                      ),
                                    ),
                                  ),
                                ),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.anchor_rounded, size: 17),
                                          SizedBox(width: 5),
                                          Text(
                                            'Cambiar Ancla',
                                            style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 13,
                                            ),
                                          ),
                                          SizedBox(width: 4),
                                          Icon(
                                            Icons.swap_horiz_rounded,
                                            size: 17,
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '⚓ $numeroAncla  ⇄  $numeroColocar',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          _buildDadoWidget(
                            valor: dado2,
                            esAncla: anclaSeleccionada == 2,
                            onTap: () {
                              if (service?.canPlay != false &&
                                  _casillaJugada == null) {
                                unawaited(
                                  AudioService.instance.reproducirSelect(),
                                );
                                setState(() => anclaSeleccionada = 2);
                              }
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final boardSide = max(
                        180.0,
                        min(constraints.maxWidth - 32.0, constraints.maxHeight - 8.0),
                      );
                      final cellFontSize = (boardSide / 7 * 0.42).clamp(13.0, 24.0);
                      return Center(
                        child: SizedBox.square(
                          dimension: boardSide,
                          child: BoardFrame(
                            key: const ValueKey('game-board-frame'),
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                GridView.builder(
                                physics: const NeverScrollableScrollPhysics(),
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 7,
                                      crossAxisSpacing: 4,
                                      mainAxisSpacing: 4,
                                    ),
                                itemCount: 49,
                                itemBuilder: (context, index) {
                                  int fila = index ~/ 7;
                                  int columna = index % 7;
                                  int valor =
                                      widget.tablero.celdas[fila][columna];
                                  Region region = _obtenerRegionCasilla(
                                    fila,
                                    columna,
                                  );
                                  final zoneIndex = widget.tablero.zonas
                                      .indexWhere(
                                        (zone) => zone.posiciones.any(
                                          (position) =>
                                              position[0] == fila &&
                                              position[1] == columna,
                                        ),
                                      );
                                  final isHighlightedZone =
                                      zoneIndex >= 0 &&
                                      zoneIndex == _zonaResaltada;
                                  final isGlowingZone =
                                      zoneIndex >= 0 &&
                                      _zonasBrillando.contains(zoneIndex);

                                  bool esValida = posicionesValidas.any(
                                    (p) => p[0] == fila && p[1] == columna,
                                  );

                                  return Tooltip(
                                    key: ValueKey('casilla-juego-$fila-$columna'),
                                    message: _mensajeCasilla(
                                      fila,
                                      columna,
                                      esValida,
                                    ),
                                    preferBelow: false,
                                    waitDuration: const Duration(
                                      milliseconds: 350,
                                    ),
                                    child: MouseRegion(
                                      cursor: esValida
                                          ? SystemMouseCursors.click
                                          : SystemMouseCursors.basic,
                                      child: GestureDetector(
                                        onTap: () =>
                                            _alTocarCasilla(fila, columna),
                                        child: AnimatedContainer(
                                          duration: const Duration(
                                            milliseconds: 250,
                                          ),
                                          decoration: BoxDecoration(
                                            color: esValida
                                                ? Colors.amber.shade300
                                                : isGlowingZone
                                                ? Color.lerp(
                                                    _colorParaRegion(region),
                                                    Colors.amberAccent,
                                                    0.48,
                                                  )
                                                : isHighlightedZone
                                                ? Color.lerp(
                                                    _colorParaRegion(region),
                                                    Colors.lightBlueAccent,
                                                    0.55,
                                                  )
                                                : _colorParaRegion(region),
                                            border: Border.all(
                                              color: esValida
                                                  ? Colors.amber.shade900
                                                  : isGlowingZone
                                                  ? Colors.amber.shade700
                                                  : isHighlightedZone
                                                  ? Colors.deepPurple
                                                  : Colors.black26,
                                              width: esValida
                                                  ? 3.5
                                                  : isGlowingZone
                                                  ? 3.5
                                                  : isHighlightedZone
                                                  ? 4
                                                  : 1.0,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                            boxShadow: esValida
                                                ? [
                                                    BoxShadow(
                                                      color: Colors.amber
                                                          .withValues(
                                                            alpha: 0.6,
                                                          ),
                                                      blurRadius: 8,
                                                      spreadRadius: 2,
                                                    ),
                                                  ]
                                                : isGlowingZone
                                                ? [
                                                    BoxShadow(
                                                      color: Colors.amberAccent
                                                          .withValues(
                                                            alpha: 0.75,
                                                          ),
                                                      blurRadius: 10,
                                                      spreadRadius: 2,
                                                    ),
                                                  ]
                                                : isHighlightedZone
                                                ? [
                                                    BoxShadow(
                                                      color: Colors.deepPurple
                                                          .withValues(
                                                            alpha: 0.6,
                                                          ),
                                                      blurRadius: 8,
                                                      spreadRadius: 2,
                                                    ),
                                                  ]
                                                : null,
                                          ),
                                          child: Center(
                                            child: esValida
                                                ? Text(
                                                    '+$numeroColocar',
                                                    style: TextStyle(
                                                      fontSize: max(
                                                        12.0,
                                                        cellFontSize - 2,
                                                      ),
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color:
                                                          Colors.amber.shade900,
                                                    ),
                                                  )
                                                : Text(
                                                    valor == 0 ? '' : '$valor',
                                                    style: TextStyle(
                                                      fontSize: cellFontSize,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: Colors.black87,
                                                    ),
                                                  ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                              for (final popup in _popupsZonas)
                                Positioned(
                                  left: (popup.relX * boardSide) - 36,
                                  top: (popup.relY * boardSide) - 18,
                                  child: IgnorePointer(
                                    child: TweenAnimationBuilder<double>(
                                      key: ValueKey(
                                        'floating-zone-points-anim-${popup.id}',
                                      ),
                                      tween: Tween(begin: 0.0, end: 1.0),
                                      duration: const Duration(
                                        milliseconds: 1100,
                                      ),
                                      curve: Curves.easeOutCubic,
                                      builder: (context, t, child) {
                                        final opacity = t < 0.7
                                            ? 1.0
                                            : ((1.0 - t) / 0.3).clamp(0.0, 1.0);
                                        return Opacity(
                                          opacity: opacity,
                                          child: Transform.translate(
                                            offset: Offset(0, -28 * t),
                                            child: child,
                                          ),
                                        );
                                      },
                                      child: Container(
                                        key: ValueKey(
                                          'floating-zone-points-${popup.zoneIndex}',
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.amber.shade700,
                                          borderRadius: BorderRadius.circular(
                                            14,
                                          ),
                                          boxShadow: [
                                            BoxShadow(
                                              color: Colors.black.withValues(
                                                alpha: 0.3,
                                              ),
                                              blurRadius: 6,
                                              offset: const Offset(0, 2),
                                            ),
                                          ],
                                        ),
                                        child: Text(
                                          '+${popup.points} pts',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w900,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                if (_zonaResaltada != null &&
                                    _nombreCapturadorZonaResaltada != null &&
                                    _zonaResaltada! >= 0 &&
                                    _zonaResaltada! <
                                        widget.tablero.zonas.length)
                                  Builder(
                                    builder: (context) {
                                      final zona =
                                          widget.tablero.zonas[_zonaResaltada!];
                                      var sumRow = 0.0;
                                      var sumCol = 0.0;
                                      for (final pos in zona.posiciones) {
                                        sumRow += pos[0];
                                        sumCol += pos[1];
                                      }
                                      final count = max(
                                        1,
                                        zona.posiciones.length,
                                      );
                                      final relX =
                                          (((sumCol / count) + 0.5) / 7.0)
                                              .clamp(0.22, 0.78);
                                      final relY =
                                          (((sumRow / count) + 0.5) / 7.0)
                                              .clamp(0.14, 0.86);
                                      final innerSide = max(
                                        120.0,
                                        boardSide - 28.0,
                                      );
                                      return Positioned(
                                        left: max(
                                          4.0,
                                          (relX * innerSide) - 72.0,
                                        ),
                                        top: max(
                                          4.0,
                                          (relY * innerSide) - 18.0,
                                        ),
                                        child: Material(
                                          key: ValueKey(
                                            'captured-zone-board-label-$_zonaResaltada',
                                          ),
                                          elevation: 6,
                                          color: Colors.deepPurple.shade700,
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                          child: InkWell(
                                            borderRadius: BorderRadius.circular(
                                              16,
                                            ),
                                            onTap: () {
                                              setState(() {
                                                _zonaResaltada = null;
                                                _nombreCapturadorZonaResaltada =
                                                    null;
                                              });
                                            },
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 10,
                                                    vertical: 5,
                                                  ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  const Icon(
                                                    Icons.flag_rounded,
                                                    color: Colors.amberAccent,
                                                    size: 14,
                                                  ),
                                                  const SizedBox(width: 5),
                                                  ConstrainedBox(
                                                    constraints:
                                                        const BoxConstraints(
                                                          maxWidth: 150,
                                                        ),
                                                    child: Text(
                                                      'Zona ${_zonaResaltada! + 1} · $_nombreCapturadorZonaResaltada',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        color: Colors.white,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                        fontSize: 12,
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 4),
                                                  const Icon(
                                                    Icons.close,
                                                    color: Colors.white70,
                                                    size: 13,
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: partidaFinalizada
                      ? SizedBox(
                          width: double.infinity,
                          height: 50,
                          child: ElevatedButton.icon(
                            key: const ValueKey('reopen-endgame-dialog-button'),
                            onPressed: () {
                              unawaited(
                                AudioService.instance.reproducirSelect(),
                              );
                              if (service != null) {
                                _mostrarResultadoMultijugador();
                              } else {
                                _mostrarDialogoResultadoIndividual();
                              }
                            },
                            icon: const Icon(Icons.emoji_events_rounded),
                            label: const Text(
                              'Menú de partida finalizada',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.amber.shade700,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        )
                      : Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 50,
                          child: OutlinedButton.icon(
                            key: const ValueKey('undo-move-button'),
                            onPressed:
                                _casillaJugada == null ||
                                    partidaFinalizada ||
                                    service?.canPlay == false ||
                                    esperandoJugadores
                                ? null
                                : _deshacerJugada,
                            icon: const Icon(Icons.undo),
                            label: const Text('Deshacer'),
                            style: OutlinedButton.styleFrom(
                              backgroundColor:
                                  Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? const Color(0xFF2B1C1E).withValues(
                                      alpha: 0.95,
                                    )
                                  : Colors.white.withValues(alpha: 0.95),
                              disabledBackgroundColor:
                                  Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? Colors.grey.shade900.withValues(alpha: 0.80)
                                  : Colors.white.withValues(alpha: 0.78),
                              foregroundColor:
                                  Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? Colors.red.shade300
                                  : Colors.red.shade700,
                              side: BorderSide(
                                color: Colors.red.shade400,
                                width: 2,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: SizedBox(
                          height: 50,
                          child: ElevatedButton.icon(
                            onPressed: partidaFinalizada
                                ? null
                                : esperandoConexion
                                ? null
                                : esperandoJugadores
                                ? null
                                : _casillaJugada == null
                                ? _confirmarSaltarTurno
                                : _siguienteTurno,
                            icon: Icon(
                              esperandoJugadores
                                  ? Icons.hourglass_top
                                  : _casillaJugada == null
                                  ? Icons.skip_next
                                  : Icons.arrow_forward,
                            ),
                            label: Text(
                              esperandoConexion
                                  ? 'RECONECTANDO...'
                                  : esperandoJugadores
                                  ? 'ESPERANDO A LOS JUGADORES'
                                  : _casillaJugada == null
                                  ? 'SALTAR TURNO'
                                  : 'Avanzar Turno',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _casillaJugada == null
                                  ? Colors.orange.shade700
                                  : Colors.green.shade600,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (_mensajeRapidoActivo != null)
              Positioned(
                top: 8,
                left: 48,
                right: 48,
                child: IgnorePointer(
                  child: Center(
                    child: Material(
                      key: const ValueKey('quick-chat-banner'),
                      elevation: 6,
                      borderRadius: BorderRadius.circular(20),
                      color: _mensajeRapidoActivo!.isPrivate
                          ? Colors.purple.shade700
                          : Colors.teal.shade700,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _mensajeRapidoActivo!.isPrivate
                                  ? Icons.lock_rounded
                                  : Icons.chat_bubble_rounded,
                              color: Colors.white,
                              size: 16,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                '${_mensajeRapidoActivo!.senderUsername}: ${_mensajeRapidoActivo!.text}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_openSidePanel != null)
              Positioned.fill(
                child: FadeTransition(
                  key: const ValueKey('drawer-backdrop'),
                  opacity: _drawerController,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _closeSidePanel,
                    child: const ColoredBox(color: Colors.black54),
                  ),
                ),
              ),
            if (_openSidePanel == _GameSidePanel.players)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: min(MediaQuery.of(context).size.width * 0.88, 380.0),
                child: SlideTransition(
                  position: _leftDrawerPosition,
                  child: _buildPlayersDrawer(),
                ),
              ),
            if (_openSidePanel == _GameSidePanel.instructions)
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                width: min(MediaQuery.of(context).size.width * 0.88, 380.0),
                child: SlideTransition(
                  position: _rightDrawerPosition,
                  child: _buildInstructionsDrawer(),
                ),
              ),
            if (widget.multiplayer != null)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 40,
                child: Center(
                  child: _buildDrawerTab(
                    isLeft: true,
                    label: 'Jugadores conectados',
                    isActive: _openSidePanel == _GameSidePanel.players,
                    onTap: () => _toggleSidePanel(_GameSidePanel.players),
                  ),
                ),
              ),
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: 40,
              child: Center(
                child: _buildDrawerTab(
                  isLeft: false,
                  label: 'Instrucciones',
                  isActive: _openSidePanel == _GameSidePanel.instructions,
                  onTap: () => _toggleSidePanel(_GameSidePanel.instructions),
                ),
              ),
            ),
            if (service != null && _tableroObservadoPlayerId != null)
              _buildSpectatorBoardOverlay(service, areaConstraints),
          ],
        ),
        ),
        ),
      ),
    );
  }

  Widget _buildDadoWidget({
    required int valor,
    required bool esAncla,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedBuilder(
        animation: _diceRollController,
        builder: (context, child) {
          final t = Curves.easeOutBack.transform(
            _diceRollController.value.clamp(0.0, 1.0),
          );
          final angle = _diceRollController.isAnimating ? t * 2 * pi : 0.0;
          final scale = _diceRollController.isAnimating
              ? 1.0 + 0.14 * sin(_diceRollController.value * pi)
              : 1.0;
          return Transform.rotate(
            angle: angle,
            child: Transform.scale(scale: scale, child: child),
          );
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: 65,
          height: 65,
          decoration: BoxDecoration(
            color: esAncla ? Colors.blue.shade700 : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: esAncla ? Colors.blue.shade900 : Colors.grey.shade400,
              width: esAncla ? 3.5 : 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.12),
                blurRadius: 4,
                offset: const Offset(2, 2),
              ),
            ],
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '$valor',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.bold,
                  color: esAncla ? Colors.white : Colors.black87,
                ),
              ),
              if (esAncla)
                const Text(
                  'ANCLA',
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                    letterSpacing: 0.8,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Color _colorParaRegion(Region region) {
    switch (region) {
      case Region.amarillo:
        return Colors.amber.shade200;
      case Region.verde:
        return Colors.green.shade200;
      case Region.azul:
        return Colors.blue.shade200;
      case Region.lila:
        return Colors.purple.shade200;
      case Region.rojo:
        return Colors.red.shade200;
      case Region.blanco:
        return Colors.white;
      case Region.naranja:
        return Colors.orange.shade200;
    }
  }
}

class _FinalBoardsDialog extends StatefulWidget {
  const _FinalBoardsDialog({
    required this.boardId,
    required this.players,
    required this.boards,
  });

  final int boardId;
  final List<MultiplayerPlayer> players;
  final Map<String, List<int>> boards;

  @override
  State<_FinalBoardsDialog> createState() => _FinalBoardsDialogState();
}

class _FinalBoardsDialogState extends State<_FinalBoardsDialog> {
  String? _selectedPlayerId;

  @override
  Widget build(BuildContext context) {
    final selectedPlayer = widget.players
        .where((player) => player.id == _selectedPlayerId)
        .firstOrNull;
    final maxHeight = min(MediaQuery.sizeOf(context).height * 0.62, 560.0);

    return AlertDialog(
      title: Text(
        selectedPlayer == null
            ? 'Tableros de la partida'
            : 'Tablero de ${selectedPlayer.username}',
      ),
      content: SizedBox(
        width: 420,
        height: maxHeight,
        child: selectedPlayer == null
            ? _buildBoardList()
            : _buildSelectedBoard(selectedPlayer),
      ),
      actions: [
        if (_selectedPlayerId != null)
          TextButton(
            onPressed: () => setState(() => _selectedPlayerId = null),
            child: const Text('Volver'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cerrar'),
        ),
      ],
    );
  }

  Widget _buildBoardList() {
    if (widget.boards.isEmpty) {
      return const Center(
        child: Text('No hay tableros compartidos para mostrar.'),
      );
    }

    return ListView(
      children: [
        for (final player in widget.players)
          if (widget.boards.containsKey(player.id))
            Card(
              margin: const EdgeInsets.only(bottom: 12),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: ValueKey('select-final-board-${player.id}'),
                onTap: () => setState(() => _selectedPlayerId = player.id),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '${player.username} · ${player.score} pts',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      _PlayerBoardPreview(
                        key: ValueKey('final-board-${player.id}'),
                        boardId: widget.boardId,
                        values: widget.boards[player.id]!,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        if (widget.players.any(
          (player) => !widget.boards.containsKey(player.id),
        ))
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Los tableros que faltan no fueron compartidos por el servidor.',
              textAlign: TextAlign.center,
            ),
          ),
      ],
    );
  }

  Widget _buildSelectedBoard(MultiplayerPlayer player) {
    final values = widget.boards[player.id];
    if (values == null) {
      return const Center(
        child: Text('Este tablero no fue compartido por el servidor.'),
      );
    }

    return SingleChildScrollView(
      child: Column(
        children: [
          Text('${player.username} · ${player.score} pts'),
          const SizedBox(height: 12),
          _PlayerBoardPreview(
            key: ValueKey('final-board-detail-${player.id}'),
            boardId: widget.boardId,
            values: values,
            height: min(MediaQuery.sizeOf(context).width * 0.82, 360.0),
          ),
        ],
      ),
    );
  }
}

class _PlayerBoardPreview extends StatelessWidget {
  const _PlayerBoardPreview({
    super.key,
    required this.boardId,
    required this.values,
    this.height = 220,
    this.fontSize = 16,
  });

  final int boardId;
  final List<int> values;
  final double height;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final board = crearTablero(boardId);
    return SizedBox(
      height: height,
      child: BoardFrame(
        key: const ValueKey('preview-board-frame'),
        compact: true,
        child: GridView.builder(
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            crossAxisSpacing: 3,
            mainAxisSpacing: 3,
          ),
          itemCount: 49,
          itemBuilder: (context, index) {
            final row = index ~/ 7;
            final column = index % 7;
            final region = board.zonas
                .firstWhere(
                  (zone) => zone.posiciones.any(
                    (position) => position[0] == row && position[1] == column,
                  ),
                )
                .region;
            return DecoratedBox(
              decoration: BoxDecoration(
                color: _regionColor(region),
                border: Border.all(color: Colors.black26),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Center(
                child: Text(
                  values[index] == 0 ? '' : '${values[index]}',
                  style: TextStyle(
                    fontSize: fontSize,
                    fontWeight: FontWeight.bold,
                    color: Colors.black87,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Color _regionColor(Region region) {
    switch (region) {
      case Region.amarillo:
        return Colors.amber.shade200;
      case Region.verde:
        return Colors.green.shade200;
      case Region.azul:
        return Colors.blue.shade200;
      case Region.lila:
        return Colors.purple.shade200;
      case Region.rojo:
        return Colors.red.shade200;
      case Region.blanco:
        return Colors.white;
      case Region.naranja:
        return Colors.orange.shade200;
    }
  }
}
