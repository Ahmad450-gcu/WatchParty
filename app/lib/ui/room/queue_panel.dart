import 'package:flutter/material.dart';

import '../../room/models.dart';
import '../../room/room_controller.dart';
import '../icons.dart';
import '../kit.dart';
import '../platform.dart';
import '../theme.dart';

class QueuePanel extends StatelessWidget {
  const QueuePanel({required this.room, required this.onAdd, super.key});
  final RoomController room;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final state = room.room!;
    final queue = state.queue;
    return Column(
      children: [
        if (state.current case final now?) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              children: [
                const SectionLabel('Now playing'),
                const SizedBox(height: 8),
                _Item(item: now, addedBy: null),
              ],
            ),
          ),
          const Divider(),
        ],
        Expanded(
          child: queue.isEmpty
              ? const EmptyNote(
                  icon: Ic.queue,
                  title: 'Nothing up next',
                  body: 'Add something and it will play when this ends.',
                )
              : ReorderableListView.builder(
                  buildDefaultDragHandles: false,
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: queue.length,
                  onReorderItem: (from, to) => room.moveInQueue(queue[from].id, to),
                  proxyDecorator: (child, _, _) => Material(
                    color: Palette.hover,
                    borderRadius: Shape.control,
                    elevation: 8,
                    child: child,
                  ),
                  itemBuilder: (context, i) => _Entry(
                    key: ValueKey(queue[i].id),
                    index: i,
                    item: queue[i],
                    addedBy: state.member(queue[i].addedBy)?.name,
                    canMove: state.canControl && queue.length > 1,
                    onRemove: state.canControl || queue[i].addedBy == state.me
                        ? () => room.removeFromQueue(queue[i].id)
                        : null,
                  ),
                ),
        ),
        if (state.canControl)
          Padding(
            padding: const EdgeInsets.all(12),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: onAdd,
                icon: const Icon(Ic.plus),
                label: const Text('Add to queue'),
              ),
            ),
          ),
      ],
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({required this.item, required this.addedBy});
  final MediaItem item;
  final String? addedBy;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Cover.of(item, width: 68),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Type.label.copyWith(height: 1.3),
                ),
                const SizedBox(height: 2),
                Text(
                  [item.sourceLabel, if (addedBy != null) 'added by $addedBy'].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Type.small,
                ),
              ],
            ),
          ),
        ],
      );
}

class _Entry extends StatefulWidget {
  const _Entry({
    required this.index,
    required this.item,
    required this.addedBy,
    required this.canMove,
    required this.onRemove,
    super.key,
  });

  final int index;
  final MediaItem item;
  final String? addedBy;
  final bool canMove;
  final VoidCallback? onRemove;

  @override
  State<_Entry> createState() => _EntryState();
}

class _EntryState extends State<_Entry> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 6),
          padding: const EdgeInsets.fromLTRB(10, 7, 4, 7),
          decoration: BoxDecoration(
            color: _hover ? Palette.hairline : null,
            borderRadius: Shape.control,
          ),
          child: Row(
            children: [
              Expanded(child: _Item(item: widget.item, addedBy: widget.addedBy)),
              if (widget.onRemove != null)
                IconButton(
                  tooltip: 'Remove ${widget.item.title}',
                  icon: const Icon(Ic.close, size: 15),
                  onPressed: widget.onRemove,
                ),
              if (widget.canMove)
                Tooltip(
                  message: 'Drag to reorder',
                  child: ReorderableDragStartListener(
                    index: widget.index,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: Padding(
                        padding: EdgeInsets.all(isDesktop ? 6 : 12),
                        child: const Icon(Ic.drag, size: 17, color: Palette.muted),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
}
