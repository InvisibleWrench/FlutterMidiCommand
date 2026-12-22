import 'dart:typed_data';

/// Reassembles a SysEx message from the events the ALSA sequencer delivers.
///
/// The kernel's sequencer hands a SysEx message on as several
/// `SND_SEQ_EVENT_SYSEX` events of at most 256 bytes each (a USB MIDI port's
/// `snd-seq-midi` client splits it so): the first starts with `0xF0`, only the
/// last ends with `0xF7`. Decoded one by one, each piece reached listeners as
/// a packet of its own, although a [MidiPacket] is one complete message. One
/// assembler belongs to one source port, so two ports receiving SysEx at the
/// same time do not interleave.
///
/// The same rules as the Windows transport's assembler: an unterminated
/// message is capped, an abandoned one is closed with a synthesised `0xF7`,
/// and bytes outside a message are dropped.
class LinuxSysExAssembler {
  LinuxSysExAssembler({this.maxLength = 65536});

  /// Largest message this assembler will build before force-terminating it, so
  /// a device that never sends `0xF7` cannot make the buffer grow without
  /// bound. Counts the opening `0xF0` and the synthesised `0xF7`.
  final int maxLength;

  final List<int> _buffer = [];

  /// Whether a message is open. Bytes arriving outside one are dropped, so a
  /// stream that has already been force-terminated cannot keep producing
  /// headless fragments.
  bool _inMessage = false;

  int get _cap => maxLength < 2 ? 2 : maxLength;

  /// Adds the bytes of one decoded `SND_SEQ_EVENT_SYSEX` event, returning every
  /// message it completes.
  ///
  /// Usually empty (the message is still being assembled) or a single message.
  /// It holds two only when an event opens a new SysEx while a previous one is
  /// still pending *and* closes the new one as well: the abandoned message is
  /// terminated with a synthesised `0xF7` and returned first.
  List<Uint8List> add(Uint8List piece) {
    final messages = <Uint8List>[];
    if (piece.isEmpty) {
      return messages;
    }

    for (final byte in piece) {
      if (byte == 0xF0) {
        // A new message while one is still open means the device never
        // terminated the previous one.
        if (_buffer.isNotEmpty) {
          messages.add(_close());
        }
        _inMessage = true;
      }
      if (!_inMessage) {
        continue;
      }
      _buffer.add(byte);
      if (byte == 0xF7) {
        messages.add(_take());
      } else if (_buffer.length >= _cap - 1) {
        messages.add(_close());
      }
    }

    return messages;
  }

  /// Drops any message in progress.
  void reset() {
    _buffer.clear();
    _inMessage = false;
  }

  /// Takes the assembled message, which already ends with `0xF7`.
  Uint8List _take() {
    final message = Uint8List.fromList(_buffer);
    _buffer.clear();
    _inMessage = false;
    return message;
  }

  /// Terminates an unfinished message with a synthesised `0xF7` and takes it.
  Uint8List _close() {
    _buffer.add(0xF7);
    return _take();
  }
}

/// One [LinuxSysExAssembler] per source port (ALSA `client:port`).
///
/// A port that goes away in the middle of a SysEx message leaves its partial
/// message behind. The sequencer usually hands a replugged USB device the same
/// client number, so the stale bytes would come out ahead of its next SysEx as
/// a truncated message closed with a synthesised `0xF7`. The receive loop
/// therefore forgets a port when it exits, when its client exits, and when our
/// subscription to it ends.
class LinuxSysExAssemblers {
  final Map<(int, int), LinuxSysExAssembler> _byPort = {};

  /// Adds one decoded `SND_SEQ_EVENT_SYSEX` event from `client:port`, returning
  /// every message it completes (see [LinuxSysExAssembler.add]).
  List<Uint8List> add(int client, int port, Uint8List piece) =>
      (_byPort[(client, port)] ??= LinuxSysExAssembler()).add(piece);

  /// Drops the message in progress from `client:port`, if any.
  void forgetPort(int client, int port) => _byPort.remove((client, port));

  /// Drops the messages in progress from every port of [client].
  void forgetClient(int client) =>
      _byPort.removeWhere((key, _) => key.$1 == client);
}
