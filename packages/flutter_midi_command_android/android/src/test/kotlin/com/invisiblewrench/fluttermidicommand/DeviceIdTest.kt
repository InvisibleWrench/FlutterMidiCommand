package com.invisiblewrench.fluttermidicommand

import kotlin.test.Test
import kotlin.test.assertEquals

/**
 * Regression tests for issue #194: on Android 12+ reading
 * `BluetoothDevice.address` without `BLUETOOTH_CONNECT` throws
 * `SecurityException`, which made device listing fail whenever a BLE MIDI
 * device was open in MidiManager.
 */
class DeviceIdTest {

    @Test
    fun usesAddressWhenReadable() {
        assertEquals("AA:BB:CC:DD:EE:FF", Device.bluetoothDeviceId("7") { "AA:BB:CC:DD:EE:FF" })
    }

    @Test
    fun fallsBackWhenPermissionIsMissing() {
        assertEquals(
            "7",
            Device.bluetoothDeviceId("7") { throw SecurityException("Need android.permission.BLUETOOTH_CONNECT") },
        )
    }

    @Test
    fun fallsBackWhenDeviceIsMissing() {
        assertEquals("7", Device.bluetoothDeviceId("7") { null })
    }
}
