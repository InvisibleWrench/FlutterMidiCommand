package com.invisiblewrench.fluttermidicommand

import android.bluetooth.BluetoothDevice
import android.media.midi.MidiDevice
import android.media.midi.MidiDeviceInfo
import android.media.midi.MidiReceiver

abstract class Device {
    var id:String
    var type:String
    lateinit var midiDevice: MidiDevice
    protected var receiver:MidiReceiver? = null

    constructor(id: String, type: String) {
        this.id = id
        this.type = type
    }

    abstract fun connect()

    abstract fun send(data: ByteArray, timestamp: Long?)

    abstract fun close()

    companion object {
        private const val PORT_SUFFIX = "#port="

        fun deviceIdForInfo(info: MidiDeviceInfo): String {
            val systemId = info.id.toString()
            if (info.type != MidiDeviceInfo.TYPE_BLUETOOTH) {
                return systemId
            }
            return bluetoothDeviceId(systemId) {
                (info.properties.get(MidiDeviceInfo.PROPERTY_BLUETOOTH_DEVICE) as? BluetoothDevice)?.address
            }
        }

        /**
         * Prefers the Bluetooth address, which stays the same across reconnects,
         * and falls back to [systemId] when it cannot be read. On Android 12+
         * reading `BluetoothDevice.address` needs `BLUETOOTH_CONNECT`, which this
         * package does not declare or request (issue #194): without the fallback,
         * listing devices threw `SecurityException` whenever a BLE MIDI device
         * was open in MidiManager.
         */
        internal fun bluetoothDeviceId(systemId: String, readAddress: () -> String?): String {
            return try {
                readAddress() ?: systemId
            } catch (e: SecurityException) {
                systemId
            }
        }

        fun logicalDeviceId(baseId: String, portIndex: Int): String {
            return "$baseId$PORT_SUFFIX$portIndex"
        }

        fun baseDeviceId(logicalId: String): String {
            return logicalId.substringBefore(PORT_SUFFIX)
        }

        fun portIndex(logicalId: String): Int {
            return logicalId.substringAfter(PORT_SUFFIX, "0").toIntOrNull() ?: 0
        }
    }
}
