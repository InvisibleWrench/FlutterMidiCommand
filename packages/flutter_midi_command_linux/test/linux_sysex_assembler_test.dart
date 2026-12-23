import 'dart:typed_data';

import 'package:flutter_midi_command_linux/src/linux_sysex_assembler.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Uint8List piece(List<int> bytes) => Uint8List.fromList(bytes);

  List<List<int>> add(LinuxSysExAssembler assembler, List<int> bytes) =>
      assembler.add(piece(bytes)).map((m) => m.toList()).toList();

  test('assembles a SysEx the sequencer split into 256-byte events', () {
    // the shape snd-seq-midi delivers: F0 + 255 bytes, 256, ..., the rest + F7
    final message = [0xF0, for (var i = 0; i < 640; i++) i & 0x7F, 0xF7];
    final assembler = LinuxSysExAssembler();
    final out = <List<int>>[];
    for (var i = 0; i < message.length; i += 256) {
      final end = i + 256 < message.length ? i + 256 : message.length;
      final got = add(assembler, message.sublist(i, end));
      if (end < message.length) {
        expect(got, isEmpty, reason: 'still coming');
      }
      out.addAll(got);
    }
    expect(out, [message], reason: 'each 256-byte piece used to be a packet');
  });

  test('delivers a SysEx contained in one event', () {
    expect(add(LinuxSysExAssembler(), [0xF0, 0x01, 0xF7]), [
      [0xF0, 0x01, 0xF7],
    ]);
  });

  test('terminates an abandoned message when a new one starts', () {
    final assembler = LinuxSysExAssembler();

    expect(add(assembler, [0xF0, 0x01, 0x02]), isEmpty);
    expect(add(assembler, [0xF0, 0x03, 0xF7]), [
      [0xF0, 0x01, 0x02, 0xF7],
      [0xF0, 0x03, 0xF7],
    ]);
  });

  test('caps a message the device never terminates, then recovers', () {
    final assembler = LinuxSysExAssembler(maxLength: 64);

    final messages = add(assembler, [0xF0, ...List<int>.filled(70000, 0x01)]);

    expect(messages, hasLength(1), reason: 'one capped frame, not a torrent');
    expect(messages.single, hasLength(64));
    expect(messages.single.first, 0xF0);
    expect(messages.single.last, 0xF7);
    expect(
      add(assembler, [0xF0, 0x02, 0xF7]),
      [
        [0xF0, 0x02, 0xF7],
      ],
      reason: 'the assembler keeps working after the cap',
    );
  });

  test(
    'a headless piece is dropped, and reset drops a message in progress',
    () {
      final assembler = LinuxSysExAssembler();

      expect(add(assembler, [0x02, 0xF7]), isEmpty);
      add(assembler, [0xF0, 0x01]);
      assembler.reset();
      expect(add(assembler, [0x02, 0xF7]), isEmpty);
    },
  );

  test('two assemblers (two source ports) do not share state', () {
    final a = LinuxSysExAssembler();
    final b = LinuxSysExAssembler();

    add(a, [0xF0, 0x01]);
    add(b, [0xF0, 0x0A]);

    expect(add(a, [0x02, 0xF7]), [
      [0xF0, 0x01, 0x02, 0xF7],
    ]);
    expect(add(b, [0x0B, 0xF7]), [
      [0xF0, 0x0A, 0x0B, 0xF7],
    ]);
  });

  group('LinuxSysExAssemblers', () {
    List<List<int>> addFrom(
      LinuxSysExAssemblers assemblers,
      int client,
      int port,
      List<int> bytes,
    ) =>
        assemblers
            .add(client, port, piece(bytes))
            .map((m) => m.toList())
            .toList();

    test('keeps the ports of a client apart', () {
      final assemblers = LinuxSysExAssemblers();
      expect(addFrom(assemblers, 20, 0, [0xF0, 0x01]), isEmpty);
      expect(addFrom(assemblers, 20, 1, [0xF0, 0x02]), isEmpty);
      expect(addFrom(assemblers, 20, 0, [0xF7]), [
        [0xF0, 0x01, 0xF7],
      ]);
      expect(addFrom(assemblers, 20, 1, [0xF7]), [
        [0xF0, 0x02, 0xF7],
      ]);
    });

    test('without a reset, a port that comes back emits the stale message', () {
      final assemblers = LinuxSysExAssemblers();
      addFrom(assemblers, 20, 0, [0xF0, 0x01, 0x02]);
      expect(addFrom(assemblers, 20, 0, [0xF0, 0x03, 0xF7]), [
        [0xF0, 0x01, 0x02, 0xF7],
        [0xF0, 0x03, 0xF7],
      ]);
    });

    test('forgetPort drops the partial message of that port only', () {
      final assemblers = LinuxSysExAssemblers();
      addFrom(assemblers, 20, 0, [0xF0, 0x01, 0x02]);
      addFrom(assemblers, 20, 1, [0xF0, 0x04]);
      assemblers.forgetPort(20, 0);
      expect(
        addFrom(assemblers, 20, 0, [0xF0, 0x03, 0xF7]),
        [
          [0xF0, 0x03, 0xF7],
        ],
        reason: 'the device was unplugged mid-dump and plugged back in',
      );
      expect(addFrom(assemblers, 20, 1, [0xF7]), [
        [0xF0, 0x04, 0xF7],
      ]);
    });

    test('forgetClient drops every port of that client only', () {
      final assemblers = LinuxSysExAssemblers();
      addFrom(assemblers, 20, 0, [0xF0, 0x01]);
      addFrom(assemblers, 20, 1, [0xF0, 0x02]);
      addFrom(assemblers, 24, 0, [0xF0, 0x05]);
      assemblers.forgetClient(20);
      expect(addFrom(assemblers, 20, 0, [0xF0, 0x03, 0xF7]), [
        [0xF0, 0x03, 0xF7],
      ]);
      expect(
        addFrom(assemblers, 20, 1, [0xF7]),
        isEmpty,
        reason: 'bytes outside a message are dropped',
      );
      expect(addFrom(assemblers, 24, 0, [0xF7]), [
        [0xF0, 0x05, 0xF7],
      ]);
    });
  });
}
