// Copyright (C) 2026 The Keystone authors
// SPDX-License-Identifier: GPL-3.0-or-later

package com.perz3us.keystone

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
import kotlin.math.PI
import kotlin.math.sin

class ToneBeeper(private val sampleRate: Int = 44100) {
    private val main = Handler(Looper.getMainLooper())
    private var busy = false

    fun play(hz: Double, ms: Int) {
        if (busy) return
        var track: AudioTrack? = null
        try {
            val frames = sampleRate * ms / 1000
            val rampFrames = sampleRate * 5 / 1000
            val pcm = ShortArray(frames) { i ->
                val gain = minOf(1.0, minOf(i, frames - 1 - i).toDouble() / rampFrames)
                (sin(2 * PI * hz * i / sampleRate) * Short.MAX_VALUE * 0.5 * gain).toInt().toShort()
            }
            val built = AudioTrack.Builder()
                .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).build())
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(sampleRate)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .build(),
                )
                .setBufferSizeInBytes(frames * 2)
                .setTransferMode(AudioTrack.MODE_STATIC)
                .build()
            track = built
            if (built.write(pcm, 0, frames) != frames) {
                built.release()
                return
            }
            var released = false
            val finish = {
                if (!released) {
                    released = true
                    built.release()
                    busy = false
                }
            }
            built.setPlaybackPositionUpdateListener(object : AudioTrack.OnPlaybackPositionUpdateListener {
                override fun onMarkerReached(track: AudioTrack?) = finish()
                override fun onPeriodicNotification(track: AudioTrack?) {}
            }, main)
            built.setNotificationMarkerPosition(frames)
            busy = true
            built.play()
            main.postDelayed(finish, ms + 200L)
        } catch (_: Exception) {
            track?.release()
            busy = false
        }
    }
}
