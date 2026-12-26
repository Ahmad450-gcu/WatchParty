import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../room/models.dart';
import '../../room/room_controller.dart';
import '../icons.dart';
import '../kit.dart';
import '../picture_editor.dart';
import '../platform.dart';
import '../theme.dart';
import 'chat_background.dart';
import 'chat_media.dart';
import 'cheers.dart';
import 'people.dart';

final _time = RegExp(r'\b(?:(\d{1,2}):)?([0-5]?\d):([0-5]\d)\b');

class ChatPanel extends StatefulWidget {
  const ChatPanel({
    required this.room,
    required this.onDone,
    this.look = ChatLook.plain,
    this.ownPicture,
    this.cramped = false,
    super.key,
  });
  final RoomController room;

  /// Leaves out the reactions, while a phone's keyboard takes the space.
  final bool cramped;
  final ChatLook look;
  final String? ownPicture;

  /// Hands the keyboard back to the film.
  final VoidCallback onDone;

  @override
  State<ChatPanel> createState() => _ChatPanelState();
}

class _ChatPanelState extends State<ChatPanel> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  late final _focus = FocusNode(onKeyEvent: _onKey);
  ChatMessage? _replyTo;

  /// Chosen but not sent yet, so that words can be added.
  ChatPicture? _picture;
  bool _preparing = false;
  final _recorder = VoiceRecorder();
  late final _playback = VoicePlayback(widget.room);

  @override
  void initState() {
    super.initState();
    _input.text = widget.room.draft;
    // Kept at every change: when the phone turns, the new chat opens before
    // this one closes.
    _input.addListener(() => widget.room.draft = _input.text);
    _recorder.addListener(_quieten);
    _playback.addListener(_quieten);
  }

  bool _recording = false;

  /// The film steps back, so that voices are heard and it is not recorded.
  void _quieten() {
    widget.room.quieten.value = _recorder.active || _playback.playing;
    if (_recorder.active != _recording) {
      setState(() => _recording = _recorder.active);
    }
  }

  Future<void> _attach(Future<Uint8List?> Function() choose) async {
    if (_preparing) return;
    setState(() => _preparing = true);
    try {
      final bytes = await choose();
      if (bytes == null) return;
      final picture = await pictureForChat(bytes);
      if (!mounted) return;
      if (picture == null) {
        showNotice(context, 'That GIF is too big. The limit is 8 MB.');
        return;
      }
      setState(() => _picture = picture);
      _focus.requestFocus();
    } on Object {
      if (mounted) showNotice(context, "That picture couldn't be opened.");
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  void _choosePicture() => unawaited(_attach(() async {
        final path = await pickImage();
        return path == null ? null : File(path).readAsBytes();
      }));

  Future<void> _record() async {
    unawaited(_playback.stop());
    final problem = await _recorder.start();
    if (problem != null && mounted) showNotice(context, problem);
  }

  Future<void> _sendVoice() async {
    final reply = _replyTo?.id;
    final clip = await _recorder.finish();
    if (!mounted) return;
    if (clip == null) {
      showNotice(context, 'That was too short to send.');
      return;
    }
    setState(() => _replyTo = null);
    await _sendClip(clip, reply);
  }

  /// A voice message that could not be sent, kept to try again.
  (VoiceClip, String?)? _unsent;

  Future<void> _sendClip(VoiceClip clip, String? reply) async {
    setState(() => _unsent = null);
    _toNewest();
    final sent = await widget.room.sendMedia(
      clip.bytes,
      replyTo: reply,
      durationMs: clip.durationMs,
      levels: clip.levels,
    );
    if (!sent && mounted) setState(() => _unsent = (clip, reply));
  }

  Future<void> _sendPicture(ChatPicture picture) async {
    final text = _input.text;
    final reply = _replyTo;
    _input.clear();
    setState(() {
      _picture = null;
      _replyTo = null;
    });
    _toNewest();
    final sent = await widget.room.sendMedia(
      picture.bytes,
      text: text,
      replyTo: reply?.id,
      width: picture.width,
      height: picture.height,
    );
    // Give it back to try again, unless something else was started.
    if (!sent && mounted && _picture == null && _input.text.isEmpty) {
      _input.text = text;
      setState(() {
        _picture = picture;
        _replyTo = reply;
      });
    }
  }

  void _toNewest() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  void dispose() {
    _recorder.removeListener(_quieten);
    _playback.removeListener(_quieten);
    final quieten = widget.room.quieten;
    // After this frame, because others redraw when it changes.
    scheduleMicrotask(() => widget.room.isDisposed ? null : quieten.value = false);
    _recorder.dispose();
    _playback.dispose();
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
      setState(() {
        _replyTo = null;
        _picture = null;
      });
      if (_recorder.active) _recorder.cancel();
      widget.onDone();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _send() {
    if (_picture case final picture?) {
      unawaited(_sendPicture(picture));
      _focus.requestFocus();
      return;
    }
    widget.room.sendChat(_input.text, replyTo: _replyTo?.id);
    _input.clear();
    setState(() => _replyTo = null);
    _focus.requestFocus();
    _toNewest();
  }

  @override
  Widget build(BuildContext context) {
    final messages = widget.room.visibleChat;
    final byId = {for (final m in messages) m.id: m};
    final onPicture = widget.look.busy;
    return LayoutBuilder(builder: (context, box) {
      // A phone on its side has room for little more than the box itself.
      final short = box.maxHeight < 260;
      return _column(messages, byId, onPicture, short);
    });
  }

  Widget _column(
    List<ChatMessage> messages,
    Map<String, ChatMessage> byId,
    bool onPicture,
    bool short,
  ) {
    final waiting = widget.room.waitingMessages;
    final busy = _picture != null || _replyTo != null || _unsent != null || _recording;
    return Column(
      children: [
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (widget.look != ChatLook.plain)
                ChatBackground(look: widget.look, own: widget.ownPicture),
              if (messages.isEmpty && short)
                const SizedBox()
              else messages.isEmpty
              ? _onSurface(onPicture, const EmptyNote(
                  icon: Ic.chat,
                  title: 'No messages yet',
                  body: 'Type a time like 12:34 to link to that moment in the film.',
                ))
              // Reversed, so the newest message stays put as others load.
              : ListView.builder(
                  controller: _scroll,
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
                  itemCount: messages.length,
                  itemBuilder: (context, i) {
                    final index = messages.length - 1 - i;
                    final message = messages[index];
                    if (message.isEvent) {
                      return _Event(
                        key: ValueKey(message.id),
                        message: message,
                        onPicture: onPicture,
                      );
                    }
                    final previous = index > 0 ? messages[index - 1] : null;
                    return _Message(
                      key: ValueKey(message.id),
                      room: widget.room,
                      message: message,
                      onPicture: onPicture,
                      repliedTo: byId[message.replyTo],
                      playback: _playback,
                      continues: previous?.userId == message.userId &&
                          !previous!.isEvent &&
                          message.replyTo == null &&
                          message.at.difference(previous.at).inMinutes < 3,
                      onReply: () {
                        setState(() => _replyTo = message);
                        _focus.requestFocus();
                      },
                    );
                  },
                ),
            ],
          ),
        ),
        if (widget.room.sendingMedia > 0 || waiting > 0)
          Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
              child: Row(
                children: [
                  const Spinner(size: 12),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      waiting == 0
                          ? 'Sending…'
                          : waiting == 1
                              ? "Your message will be sent when you're back online"
                              : "$waiting messages will be sent when you're back online",
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Type.small,
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (!widget.cramped && !(short && busy))
          Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 12, 2),
          child: CheerBar(room: widget.room),
        ),
        Padding(
          // Keeps the box, and so the keyboard, when its neighbours change.
          key: const ValueKey('composer'),
          padding: EdgeInsets.fromLTRB(12, 2, 12, short ? 6 : 12),
          child: _composer(short),
        ),
      ],
    );
  }

  /// Words straight on a photo would be hard to read.
  static Widget _onSurface(bool needed, Widget child) => !needed
      ? child
      : Center(
          child: Container(
            margin: const EdgeInsets.all(16),
            constraints: const BoxConstraints(maxHeight: 220),
            decoration: BoxDecoration(
              color: Palette.panel.withValues(alpha: 0.84),
              borderRadius: Shape.control,
            ),
            child: child,
          ),
        );

  Widget _composer(bool short) => ListenableBuilder(
        listenable: Listenable.merge([_input, _focus]),
        builder: (context, _) {
          final ready = _picture != null || _input.text.trim().isNotEmpty;
          return AnimatedContainer(
            duration: Motion.quick,
            decoration: BoxDecoration(
              color: Palette.raised,
              borderRadius: Shape.control,
              border: Border.all(
                color: _focus.hasFocus ? const Color(0x4DFFFFFF) : Palette.line,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_replyTo case final target?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 4, 0),
                    child: Row(
                      children: [
                        const Icon(Ic.reply, size: 14, color: Palette.muted),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Replying to ${target.name}: ${target.summary}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Type.small,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Cancel reply',
                          icon: const Icon(Ic.close, size: 14),
                          onPressed: () => setState(() => _replyTo = null),
                        ),
                      ],
                    ),
                  ),
                if (_unsent case (final clip, final reply)? when !_recording)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 4, 0),
                    child: Row(
                      children: [
                        const Icon(Ic.warning, size: 14, color: Palette.warn),
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Text(
                            'Voice message not sent',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Type.small,
                          ),
                        ),
                        TextButton(
                          onPressed: () => _sendClip(clip, reply),
                          child: const Text('Try again'),
                        ),
                        IconButton(
                          tooltip: 'Discard voice message',
                          icon: const Icon(Ic.close, size: 14),
                          onPressed: () => setState(() => _unsent = null),
                        ),
                      ],
                    ),
                  ),
                if (_picture case final picture? when !short)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 4, 0),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: Shape.small,
                          child: Image.memory(
                            picture.bytes,
                            width: 56,
                            height: 56,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            semanticLabel: 'The picture you are about to send',
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            picture.gif ? 'GIF ready to send' : 'Photo ready to send',
                            style: Type.small,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Remove picture',
                          icon: const Icon(Ic.close, size: 14),
                          onPressed: () => setState(() => _picture = null),
                        ),
                      ],
                    ),
                  ),
                if (_recording)
                  RecordingBar(recorder: _recorder, onSend: _sendVoice)
                else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 4, 0, 4),
                      // Without height for a line of its own, the picture takes
                      // the place of the button that chose it.
                      child: short && _picture != null
                          ? IconButton(
                              tooltip: 'Remove picture',
                              padding: const EdgeInsets.all(4),
                              icon: ClipRRect(
                                borderRadius: Shape.small,
                                child: Image.memory(
                                  _picture!.bytes,
                                  width: 32,
                                  height: 32,
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                ),
                              ),
                              onPressed: () => setState(() => _picture = null),
                            )
                          : IconButton(
                              tooltip: 'Send a photo or GIF',
                              icon: _preparing
                                  ? const Spinner()
                                  : const Icon(Ic.image, color: Palette.soft),
                              onPressed: _preparing ? null : _choosePicture,
                            ),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _input,
                        focusNode: _focus,
                        minLines: 1,
                        maxLines: short ? 1 : 4,
                        maxLength: 1000,
                        textInputAction: TextInputAction.send,
                        textCapitalization: TextCapitalization.sentences,
                        onEditingComplete: _send,
                        // GIFs and stickers from a phone's own keyboard.
                        contentInsertionConfiguration: ContentInsertionConfiguration(
                          allowedMimeTypes: const [
                            'image/gif',
                            'image/png',
                            'image/jpeg',
                            'image/webp',
                          ],
                          onContentInserted: (content) =>
                              unawaited(_attach(() async => content.data)),
                        ),
                        onChanged: (text) =>
                            text.trim().isEmpty ? null : widget.room.sayTyping(),
                        decoration: InputDecoration(
                          hintText: 'Message',
                          counterText: '',
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: EdgeInsets.fromLTRB(
                            6,
                            isDesktop ? 11 : 13,
                            4,
                            isDesktop ? 11 : 13,
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(4),
                      child: ready
                          ? IconButton(
                            tooltip: 'Send',
                            icon: const Icon(Ic.send, color: Palette.butter),
                            onPressed: _send,
                            )
                          : IconButton(
                            tooltip: 'Record a voice message',
                            icon: const Icon(Ic.mic, color: Palette.soft),
                            onPressed: _record,
                            ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      );
}

/// A quiet line, such as "Bob joined".
class _Event extends StatelessWidget {
  const _Event({required this.message, required this.onPicture, super.key});
  final ChatMessage message;
  final bool onPicture;

  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: onPicture
              ? BoxDecoration(
                  color: Palette.panel.withValues(alpha: 0.84),
                  borderRadius: Shape.small,
                )
              : null,
          child: Text(
            message.text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Type.small,
          ),
        ),
      );
}

class _Message extends StatefulWidget {
  const _Message({
    required this.playback,
    required this.room,
    required this.message,
    required this.repliedTo,
    required this.continues,
    required this.onReply,
    this.onPicture = false,
    super.key,
  });

  final RoomController room;
  final VoicePlayback playback;
  final ChatMessage message;
  final ChatMessage? repliedTo;
  final bool continues;
  final VoidCallback onReply;

  /// Whether the background is a photo, so the message needs a surface.
  final bool onPicture;

  @override
  State<_Message> createState() => _MessageState();
}

class _MessageState extends State<_Message> {
  bool _hover = false;
  final List<TapGestureRecognizer> _links = [];

  @override
  void dispose() {
    _clearLinks();
    super.dispose();
  }

  void _clearLinks() {
    for (final l in _links) {
      l.dispose();
    }
    _links.clear();
  }

  /// Turns times such as 12:34 into links to that moment.
  TextSpan _body(String text, bool canSeek) {
    _clearLinks();
    if (!canSeek) return TextSpan(text: text);
    final spans = <InlineSpan>[];
    var from = 0;
    for (final match in _time.allMatches(text)) {
      final ms = ((int.parse(match[1] ?? '0') * 60 + int.parse(match[2]!)) * 60 +
              int.parse(match[3]!)) *
          1000.0;
      final link = TapGestureRecognizer()..onTap = () => widget.room.seek(ms);
      _links.add(link);
      spans
        ..add(TextSpan(text: text.substring(from, match.start)))
        ..add(TextSpan(
          text: match[0],
          recognizer: link,
          mouseCursor: SystemMouseCursors.click,
          semanticsLabel: 'Jump to ${match[0]}',
          style: const TextStyle(
            color: Palette.butter,
            fontWeight: FontWeight.w500,
          ),
        ));
      from = match.end;
    }
    spans.add(TextSpan(text: text.substring(from)));
    return TextSpan(children: spans);
  }

  /// Quick reactions on top, then everything else that can be done.
  void _open(Offset? at, {bool reactionsOnly = false}) {
    final room = widget.room;
    final message = widget.message;
    final state = room.room!;
    final mine = message.userId == state.me;
    showActions(
      context,
      at: at,
      header: (menu) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final emoji in cheerEmoji)
            IconButton(
              tooltip: 'React $emoji',
              onPressed: () {
                Navigator.pop(menu);
                room.react(message.id, emoji);
              },
              icon: Text(
                emoji,
                style: TextStyle(fontSize: isDesktop ? 17 : 25, height: 1.2),
              ),
            ),
        ],
      ),
      [
        if (!reactionsOnly) ...[
          MenuAction(Ic.reply, 'Reply', widget.onReply),
          if (message.text.isNotEmpty) MenuAction(
            Ic.copy,
            'Copy',
            () => Clipboard.setData(ClipboardData(text: message.text)),
          ),
          if (mine || state.isHost)
            MenuAction(
              Ic.trash,
              'Delete',
              () => room.deleteMessage(message.id),
              danger: true,
            ),
          if (!mine)
            MenuAction(
              Ic.flag,
              'Report…',
              () => showReport(context, room, message.userId, message.name, message),
              danger: true,
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final state = widget.room.room!;
    final repliedTo = widget.repliedTo;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: () => _open(null),
        onSecondaryTapUp: (d) => _open(d.globalPosition),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              decoration: BoxDecoration(
                color: widget.onPicture
                    ? Palette.panel.withValues(alpha: _hover ? 0.94 : 0.84)
                    : _hover
                        ? Palette.hairline
                        : null,
                borderRadius: Shape.control,
              ),
              margin: widget.onPicture
                  ? EdgeInsets.only(top: widget.continues ? 2 : 6)
                  : null,
              padding: widget.onPicture
                  ? EdgeInsets.fromLTRB(10, widget.continues ? 4 : 7, 10, 5)
                  : EdgeInsets.fromLTRB(10, widget.continues ? 1.5 : 7, 10, 1.5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 26,
                    child: widget.continues
                        ? null
                        : Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Avatar(
                              id: message.userId,
                              name: message.name,
                              picture: widget.room.pictureOf(message.userId),
                              size: 26,
                              behind: Colors.transparent,
                            ),
                          ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!widget.continues)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Flexible(
                                child: Text(
                                  message.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: Type.label.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: Palette.seat(message.userId),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 7),
                              Text(
                                MaterialLocalizations.of(context).formatTimeOfDay(
                                  TimeOfDay.fromDateTime(message.at),
                                  alwaysUse24HourFormat:
                                      MediaQuery.alwaysUse24HourFormatOf(context),
                                ),
                                style: Type.small.copyWith(fontSize: 11),
                              ),
                            ],
                          ),
                        if (repliedTo != null)
                          Container(
                            margin: const EdgeInsets.symmetric(vertical: 3),
                            padding: const EdgeInsets.only(left: 8),
                            decoration: BoxDecoration(
                              border: Border(
                                left: BorderSide(
                                  width: 2,
                                  color: Palette.seat(repliedTo.userId),
                                ),
                              ),
                            ),
                            child: Text(
                              '${repliedTo.name}: ${repliedTo.summary}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Type.small,
                            ),
                          ),
                        if (message.media case final media?)
                          media.kind == ChatMediaKind.voice
                              ? VoiceNote(media: media, playback: widget.playback)
                              : ChatPhoto(
                                  room: widget.room,
                                  media: media,
                                  from: message.name,
                                ),
                        if (message.text.isNotEmpty) Text.rich(
                          _body(message.text, state.canControl && state.current != null),
                          style: Type.body,
                        ),
                        if (message.reactions.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 5, bottom: 4),
                            child: Wrap(
                              spacing: 4,
                              runSpacing: 4,
                              children: [
                                for (final MapEntry(key: emoji, value: people)
                                    in message.reactions.entries)
                                  _Reaction(
                                    emoji: emoji,
                                    count: people.length,
                                    mine: people.contains(state.me),
                                    onTap: () => widget.room.react(message.id, emoji),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (_hover)
              Positioned(
                right: 6,
                top: widget.continues ? -8 : 2,
                child: _toolbar(),
              ),
          ],
        ),
      ),
    );
  }

  Widget _toolbar() {
    Widget tool(IconData icon, String tip, void Function(Offset at) act) => Builder(
          builder: (button) => IconButton(
            tooltip: tip,
            style: const ButtonStyle(
              fixedSize: WidgetStatePropertyAll(Size(28, 26)),
              minimumSize: WidgetStatePropertyAll(Size(28, 26)),
              shape: WidgetStatePropertyAll(
                RoundedRectangleBorder(borderRadius: Shape.small),
              ),
            ),
            icon: Icon(icon, size: 15),
            onPressed: () => act(below(button)),
          ),
        );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Palette.raised,
        borderRadius: Shape.control,
        border: Border.all(color: Palette.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          tool(Ic.smiley, 'React', (at) => _open(at, reactionsOnly: true)),
          tool(Ic.reply, 'Reply', (_) => widget.onReply()),
          tool(Ic.more, 'Message options', _open),
        ],
      ),
    );
  }
}

class _Reaction extends StatelessWidget {
  const _Reaction({
    required this.emoji,
    required this.count,
    required this.mine,
    required this.onTap,
  });
  final String emoji;
  final int count;
  final bool mine;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: '$emoji $count${mine ? ', including you' : ''}',
        excludeSemantics: true,
        child: InkWell(
          borderRadius: Shape.small,
          onTap: onTap,
          child: AnimatedContainer(
            duration: Motion.quick,
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: mine ? Palette.butter.withValues(alpha: 0.16) : Palette.raised,
              borderRadius: Shape.small,
              border: Border.all(
                color: mine ? Palette.butter.withValues(alpha: 0.5) : Palette.hairline,
              ),
            ),
            child: Text('$emoji $count', style: Type.digits),
          ),
        ),
      );
}
