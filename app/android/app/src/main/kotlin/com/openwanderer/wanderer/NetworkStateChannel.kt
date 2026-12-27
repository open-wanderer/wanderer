package com.openwanderer.wanderer

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel

class NetworkStateChannel(context: Context, messenger: BinaryMessenger) :
    EventChannel.StreamHandler {
    private val manager = context.getSystemService(ConnectivityManager::class.java)
    private val mainHandler = Handler(Looper.getMainLooper())
    private var callback: ConnectivityManager.NetworkCallback? = null
    private var lastSent: Map<String, Any>? = null

    init {
        EventChannel(messenger, "com.openwanderer.wanderer/network_state").setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        stop()
        val next = object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
                send(describe(network, caps))
            }

            override fun onLost(network: Network) {
                send(describe(null, null))
            }

            private fun send(state: Map<String, Any>) {
                mainHandler.post { if (callback === this) emit(events, state) }
            }
        }
        callback = next
        val active = manager.activeNetwork
        emit(events, describe(active, manager.getNetworkCapabilities(active)))
        manager.registerDefaultNetworkCallback(next)
    }

    override fun onCancel(arguments: Any?) = stop()

    fun stop() {
        callback?.let { manager.unregisterNetworkCallback(it) }
        callback = null
        lastSent = null
    }

    private fun emit(events: EventChannel.EventSink, state: Map<String, Any>) {
        if (state == lastSent) return
        lastSent = state
        events.success(state)
    }

    private fun describe(network: Network?, caps: NetworkCapabilities?): Map<String, Any> {
        if (network == null || caps == null ||
            !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        ) {
            return mapOf("network" to "", "unmeteredWifi" to false)
        }
        val unmeteredWifi =
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) &&
                !caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) &&
                (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))
        return mapOf("network" to network.toString(), "unmeteredWifi" to unmeteredWifi)
    }
}
