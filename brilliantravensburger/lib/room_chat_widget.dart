import 'dart:async';

import 'package:flutter/material.dart';

import 'audio_service.dart';
import 'multiplayer_service.dart';

/// Insignia verde con la cantidad de mensajes de chat sin leer.
class UnreadChatBadge extends StatelessWidget {
  const UnreadChatBadge({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final label = count > 99 ? '99+' : '$count';
    return Container(
      key: const ValueKey('unread-chat-badge'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.green.shade600,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white, width: 1.5),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

/// Panel de chat global y privado (@usuario) con mensajes rápidos.
class RoomChatPanel extends StatefulWidget {
  const RoomChatPanel({
    super.key,
    required this.service,
    this.compact = false,
  });

  final MultiplayerService service;
  final bool compact;

  @override
  State<RoomChatPanel> createState() => _RoomChatPanelState();
}

class _RoomChatPanelState extends State<RoomChatPanel> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.service.addListener(_onServiceUpdated);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.service.setChatVisible(true);
        _scrollToBottom();
      }
    });
  }

  @override
  void dispose() {
    widget.service.setChatVisible(false);
    widget.service.removeListener(_onServiceUpdated);
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onServiceUpdated() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
  }

  void _scrollToBottom() {
    if (!_scrollController.hasClients) return;
    _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
  }

  Future<void> _send(String rawText, {bool isQuickMessage = false}) async {
    final text = rawText.trim();
    if (text.isEmpty || _sending) return;
    unawaited(AudioService.instance.reproducirSelect());
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.service.sendChatMessage(
        text,
        isQuickMessage: isQuickMessage,
      );
      if (!isQuickMessage) {
        _controller.clear();
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error.toString().replaceFirst('Exception: ', ''),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _prefillPrivateMention(String username) {
    unawaited(AudioService.instance.reproducirSelect());
    final prefix = '@$username ';
    _controller.text = prefix;
    _controller.selection = TextSelection.collapsed(offset: prefix.length);
  }

  @override
  Widget build(BuildContext context) {
    final esOscuro = Theme.of(context).brightness == Brightness.dark;
    final messages = widget.service.chatMessages;
    final myId = widget.service.playerId;
    final others = (widget.service.room?.players ?? const <MultiplayerPlayer>[])
        .where((p) => p.id != myId)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (others.isNotEmpty) ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                Text(
                  'Privado:',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: esOscuro ? Colors.white70 : Colors.black54,
                  ),
                ),
                const SizedBox(width: 6),
                for (final player in others)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ActionChip(
                      key: ValueKey('chat-mention-${player.id}'),
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        '@${player.username}',
                        style: const TextStyle(fontSize: 11),
                      ),
                      onPressed: () => _prefillPrivateMention(player.username),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
        ],
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: esOscuro
                  ? Colors.black.withValues(alpha: 0.35)
                  : Colors.blueGrey.shade50.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: esOscuro ? Colors.white24 : Colors.blueGrey.shade100,
              ),
            ),
            child: messages.isEmpty
                ? Center(
                    child: Text(
                      'Sin mensajes aún.\nUsa @nombre mensaje para hablar en privado.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: esOscuro ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  )
                : ListView.builder(
                    key: const ValueKey('room-chat-list'),
                    controller: _scrollController,
                    itemCount: messages.length,
                    itemBuilder: (context, index) {
                      final msg = messages[index];
                      final isMine = msg.senderId == myId;
                      final bubbleColor = msg.isPrivate
                          ? (esOscuro
                                ? const Color(0xFF3E2257)
                                : Colors.purple.shade50)
                          : isMine
                          ? (esOscuro
                                ? const Color(0xFF16324F)
                                : Colors.blue.shade50)
                          : (esOscuro ? const Color(0xFF232830) : Colors.white);
                      final borderColor = msg.isPrivate
                          ? (esOscuro
                                ? Colors.purple.shade300
                                : Colors.purple.shade300)
                          : (esOscuro ? Colors.white12 : Colors.black12);

                      return Align(
                        alignment: isMine
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Container(
                          key: ValueKey('chat-msg-${msg.id}'),
                          margin: const EdgeInsets.symmetric(vertical: 3),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          constraints: const BoxConstraints(maxWidth: 280),
                          decoration: BoxDecoration(
                            color: bubbleColor,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: borderColor),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (msg.isPrivate) ...[
                                    Icon(
                                      Icons.lock_outline,
                                      size: 12,
                                      color: esOscuro
                                          ? Colors.purple.shade200
                                          : Colors.purple.shade700,
                                    ),
                                    const SizedBox(width: 4),
                                  ],
                                  Flexible(
                                    child: Text(
                                      msg.isPrivate
                                          ? (isMine
                                                ? '${msg.senderUsername} → @${msg.recipientUsername ?? ''}'
                                                : '${msg.senderUsername} (Privado)')
                                          : msg.senderUsername,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: msg.isPrivate
                                            ? (esOscuro
                                                  ? Colors.purple.shade200
                                                  : Colors.purple.shade800)
                                            : (esOscuro
                                                  ? Colors.lightBlue.shade200
                                                  : Colors.blue.shade800),
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                msg.text,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final frase in mensajesRapidosChat)
              ActionChip(
                key: ValueKey('quick-chat-$frase'),
                visualDensity: VisualDensity.compact,
                label: Text(frase, style: const TextStyle(fontSize: 11.5)),
                onPressed: _sending
                    ? null
                    : () => _send(frase, isQuickMessage: true),
              ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 4),
          Text(
            _error!,
            style: TextStyle(
              fontSize: 11.5,
              color: Colors.red.shade600,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('chat-input-field'),
                controller: _controller,
                enabled: !_sending,
                textInputAction: TextInputAction.send,
                onSubmitted: (value) => _send(value),
                decoration: const InputDecoration(
                  hintText: 'Escribe o usa @nombre...',
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 10,
                  ),
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 6),
            IconButton.filled(
              key: const ValueKey('chat-send-button'),
              tooltip: 'Enviar mensaje',
              onPressed: _sending ? null : () => _send(_controller.text),
              icon: const Icon(Icons.send_rounded, size: 18),
            ),
          ],
        ),
      ],
    );
  }
}

/// Diálogo modal para abrir el chat al final de la partida.
Future<void> mostrarChatSalaDialog(
  BuildContext context, {
  required MultiplayerService service,
}) {
  unawaited(AudioService.instance.reproducirSelect());
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      key: const ValueKey('endgame-chat-dialog'),
      title: const Row(
        children: [
          Icon(Icons.chat_bubble_outline, color: Colors.blue),
          SizedBox(width: 8),
          Expanded(child: Text('Chat de la sala')),
        ],
      ),
      content: SizedBox(
        width: 420,
        height: 380,
        child: RoomChatPanel(service: service),
      ),
      actions: [
        ElevatedButton(
          onPressed: () {
            unawaited(AudioService.instance.reproducirBack());
            Navigator.of(dialogContext).pop();
          },
          child: const Text('Cerrar'),
        ),
      ],
    ),
  );
}
