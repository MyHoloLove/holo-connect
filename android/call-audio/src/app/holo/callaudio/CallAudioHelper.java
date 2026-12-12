package app.holo.callaudio;

import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioRecord;
import android.media.AudioTrack;
import android.net.LocalServerSocket;
import android.net.LocalSocket;
import android.os.IBinder;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * holo.connect's phone-side helper for talking on calls from the Mac.
 *
 * Started by holo.connect over adb as the shell user
 * ({@code CLASSPATH=… app_process / app.holo.callaudio.CallAudioHelper <socket>}). On Android 13+
 * the shell holds CALL_AUDIO_INTERCEPTION, which lets it hear a phone call's other party and play
 * sound into the call. macOS doesn't let apps carry Bluetooth call audio (SCO), so this carries it
 * over the adb connection (USB or Wi-Fi) instead.
 *
 * Protocol, on the local socket holo.connect reaches through {@code adb forward}: the helper writes
 * one line, {@code OK <hearing> <speaking>} or {@code ERR <reason>}; then it writes the other
 * party's voice and plays what it reads into the call, both 16 kHz mono 16-bit little-endian PCM.
 * It ends when the connection closes or nothing is left to hear the call with.
 *
 * {@code check} instead prints whether this phone lets apps reach a call's sound, and exits.
 *
 * Only status lines are written to stderr: never call contents or numbers.
 */
public final class CallAudioHelper {
    static final int RATE = 16_000;
    /** 20 ms of 16-bit mono. */
    static final int CHUNK = RATE / 50 * 2;

    // MediaRecorder.AudioSource values (VOICE_DOWNLINK and VOICE_CALL need CAPTURE_AUDIO_OUTPUT).
    static final int SOURCE_VOICE_DOWNLINK = 3;
    static final int SOURCE_VOICE_CALL = 4;
    // AudioAttributes.USAGE_CALL_ASSISTANT (system usage).
    static final int USAGE_CALL_ASSISTANT = 17;
    // AudioManager.CALL_REDIRECT_PSTN.
    static final int CALL_REDIRECT_PSTN = 1;
    // AudioManager modes.
    static final int MODE_IN_CALL = 2;
    static final int MODE_CALL_REDIRECT = 5;

    /** Reads in a row that may bring nothing (about 2 s) before a source counts as stopped. */
    static final int MAX_IDLE_READS = 100;
    /** Chunks of exact silence (3 s) a plain source may bring before it counts as unfed. */
    static final int MAX_SILENT_CHUNKS = 150;

    /** Ways to hear the other party, in the order they're tried. */
    enum Hearing { REDIRECTED, DOWNLINK, CALL }

    /** Ways to play into the call, in the order they're tried. */
    enum Speaking { REDIRECTED, ASSISTANT }

    private static volatile boolean accepted;

    public static void main(String[] args) {
        if (args.length == 1 && args[0].equals("check")) {
            check();
            return;
        }
        if (args.length != 1) {
            System.err.println("usage: CallAudioHelper <socket-name> | check");
            System.exit(2);
        }
        try {
            LocalServerSocket server = new LocalServerSocket(args[0]);
            // Nobody connected: don't linger on the phone.
            Thread watchdog = new Thread(() -> {
                sleep(15_000);
                if (!accepted) {
                    log("nobody connected, exiting");
                    System.exit(1);
                }
            });
            watchdog.setDaemon(true);
            watchdog.start();
            System.out.println("ready");
            System.out.flush();
            LocalSocket client = server.accept();
            accepted = true;
            server.close();
            try {
                serve(client);
            } finally {
                closeQuietly(client);
            }
        } catch (Throwable t) {
            log("failed: " + t);
            System.exit(1);
        }
        System.exit(0);
    }

    // MARK: - Serving a call

    private static void serve(LocalSocket client) throws IOException {
        OutputStream out = client.getOutputStream();
        Object audio = audioService();
        int mode = mode(audio);
        boolean interceptable = interceptable(audio);
        log("audio mode " + mode + ", interceptable " + interceptable);
        if (mode != MODE_IN_CALL && mode != MODE_CALL_REDIRECT) {
            refuse(out, "no call in progress (audio mode " + mode + ")");
            return;
        }

        List<String> reasons = new ArrayList<>();
        Opened<AudioTrack, Speaking> track = openSpeaking(interceptable ? Speaking.REDIRECTED : Speaking.ASSISTANT, reasons);
        if (track == null) {
            refuse(out, "can't play into the call: " + String.join("; ", reasons));
            return;
        }
        SpeakingSlot slot = new SpeakingSlot(track);
        Opened<AudioRecord, Hearing> record = openHearing(interceptable ? Hearing.REDIRECTED : Hearing.DOWNLINK, reasons);
        if (record == null) {
            slot.close();
            refuse(out, "can't hear the call: " + String.join("; ", reasons));
            return;
        }
        log("hearing via " + record.kind + ", speaking via " + track.kind);
        out.write(("OK " + record.kind + " " + track.kind + "\n").getBytes(StandardCharsets.UTF_8));
        out.flush();

        Thread speaker = new Thread(() -> speak(client, slot), "call-uplink");
        speaker.setDaemon(true);
        speaker.start();

        byte[] chunk = new byte[CHUNK];
        int idle = 0, silent = 0;
        boolean heard = false;
        int lastMode = mode;
        long checkedAt = System.nanoTime();
        try {
            while (true) {
                int n = record.value.read(chunk, 0, chunk.length);
                boolean stopped;
                if (n > 0) {
                    idle = 0;
                    if (!heard) {
                        for (int i = 0; i < n && !heard; i++) heard = chunk[i] != 0;
                        if (!heard) silent++;
                    }
                    // A plain source some phones open but never feed: move on rather than
                    // play silence that looks like the call working.
                    stopped = record.kind != Hearing.REDIRECTED && !heard && silent >= MAX_SILENT_CHUNKS;
                    if (!stopped) {
                        out.write(chunk, 0, n);
                        out.flush();
                    } else {
                        log("hearing via " + record.kind + " brings only silence");
                    }
                } else if (n == 0 && ++idle < MAX_IDLE_READS) {
                    sleep(20);
                    stopped = false;
                } else {
                    log("hearing via " + record.kind + " stopped (read " + n + ")");
                    stopped = true;
                }
                if (stopped) {
                    release(record.value);
                    Hearing next = after(record.kind);
                    record = next == null ? null : openHearing(next, reasons);
                    if (record == null) {
                        log("nothing left to hear the call with");
                        break;
                    }
                    log("hearing via " + record.kind + " now");
                    idle = 0;
                    silent = 0;
                    heard = false;
                    continue;
                }
                long now = System.nanoTime();
                if (now - checkedAt > 1_000_000_000L) {
                    checkedAt = now;
                    int current = mode(audio);
                    if (current != lastMode) {
                        log("audio mode " + lastMode + " -> " + current);
                        lastMode = current;
                    }
                }
            }
        } catch (IOException e) {
            // holo.connect closed the connection: the call's sound goes back to the phone.
        } finally {
            if (record != null) release(record.value);
            slot.close();
            log("call sound ended");
        }
    }

    /** Plays what holo.connect sends into the call until the connection closes. */
    private static void speak(LocalSocket client, SpeakingSlot slot) {
        byte[] chunk = new byte[CHUNK];
        int kept = 0;
        try {
            InputStream in = client.getInputStream();
            while (true) {
                int n = in.read(chunk, kept, chunk.length - kept);
                if (n <= 0) break;
                int total = kept + n;
                int whole = total - total % 2;
                if (whole > 0) {
                    Opened<AudioTrack, Speaking> track = slot.current();
                    if (track == null) break;
                    // Never wait: what the call can't take now is dropped, so the Mac's voice
                    // stays live instead of falling behind.
                    int written = track.value.write(chunk, 0, whole, AudioTrack.WRITE_NON_BLOCKING);
                    if (written < 0) {
                        log("speaking via " + track.kind + " stopped (" + written + ")");
                        Speaking next = after(track.kind);
                        List<String> reasons = new ArrayList<>();
                        Opened<AudioTrack, Speaking> reopened = next == null ? null : openSpeaking(next, reasons);
                        if (reopened == null || !slot.swap(reopened)) {
                            log("nothing left to speak into the call with");
                            break;
                        }
                        log("speaking via " + reopened.kind + " now");
                    }
                }
                kept = total - whole;
                if (kept > 0) chunk[0] = chunk[whole];
            }
        } catch (IOException ignored) {
            // Connection closed.
        }
        try {
            client.shutdownOutput();
        } catch (IOException ignored) {
        }
    }

    // MARK: - Opening the call's sound

    static final class Opened<T, K> {
        final T value;
        final K kind;

        Opened(T value, K kind) {
            this.value = value;
            this.kind = kind;
        }
    }

    /** The track playing into the call; swapped when one stops, released once. */
    static final class SpeakingSlot {
        private Opened<AudioTrack, Speaking> track;
        private boolean closed;

        SpeakingSlot(Opened<AudioTrack, Speaking> track) {
            this.track = track;
        }

        synchronized Opened<AudioTrack, Speaking> current() {
            return closed ? null : track;
        }

        synchronized boolean swap(Opened<AudioTrack, Speaking> next) {
            if (closed) {
                release(next.value);
                return false;
            }
            release(track.value);
            track = next;
            return true;
        }

        synchronized void close() {
            if (closed) return;
            closed = true;
            release(track.value);
        }
    }

    private static Hearing after(Hearing kind) {
        Hearing[] all = Hearing.values();
        return kind.ordinal() + 1 < all.length ? all[kind.ordinal() + 1] : null;
    }

    private static Speaking after(Speaking kind) {
        Speaking[] all = Speaking.values();
        return kind.ordinal() + 1 < all.length ? all[kind.ordinal() + 1] : null;
    }

    private static Opened<AudioRecord, Hearing> openHearing(Hearing start, List<String> reasons) {
        for (Hearing way = start; way != null; way = after(way)) {
            try {
                return new Opened<>(hearing(way), way);
            } catch (Throwable t) {
                reasons.add(way + ": " + t);
                log("hearing via " + way + " failed: " + t);
            }
        }
        return null;
    }

    private static Opened<AudioTrack, Speaking> openSpeaking(Speaking start, List<String> reasons) {
        for (Speaking way = start; way != null; way = after(way)) {
            try {
                return new Opened<>(speaking(way), way);
            } catch (Throwable t) {
                reasons.add(way + ": " + t);
                log("speaking via " + way + " failed: " + t);
            }
        }
        return null;
    }

    /** A recording of the other party, already recording. */
    private static AudioRecord hearing(Hearing way) throws Exception {
        AudioRecord.Builder builder = new AudioRecord.Builder()
                .setAudioFormat(format(AudioFormat.CHANNEL_IN_MONO))
                .setBufferSizeInBytes(CHUNK * 4);
        switch (way) {
            case REDIRECTED: {
                // What AudioManager.getCallDownlinkExtractionAudioRecord builds (system APIs).
                AudioAttributes.Builder attributes = new AudioAttributes.Builder();
                AudioAttributes.Builder.class.getMethod("setInternalCapturePreset", int.class)
                        .invoke(attributes, SOURCE_VOICE_DOWNLINK);
                AudioRecord.Builder.class.getMethod("setAudioAttributes", AudioAttributes.class)
                        .invoke(builder, attributes.build());
                AudioRecord.Builder.class.getMethod("setCallRedirectionMode", int.class)
                        .invoke(builder, CALL_REDIRECT_PSTN);
                break;
            }
            case DOWNLINK:
                builder.setAudioSource(SOURCE_VOICE_DOWNLINK);
                break;
            case CALL:
                builder.setAudioSource(SOURCE_VOICE_CALL);
                break;
        }
        AudioRecord record = builder.build();
        try {
            if (record.getState() != AudioRecord.STATE_INITIALIZED) throw new IllegalStateException("not initialized");
            record.startRecording();
            if (record.getRecordingState() != AudioRecord.RECORDSTATE_RECORDING) {
                throw new IllegalStateException("didn't start recording");
            }
        } catch (Exception e) {
            release(record);
            throw e;
        }
        return record;
    }

    /** A track playing into the call, already playing. */
    private static AudioTrack speaking(Speaking way) throws Exception {
        // What AudioManager.getCallUplinkInjectionAudioTrack builds (system APIs).
        AudioAttributes.Builder attributes = new AudioAttributes.Builder()
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH);
        AudioAttributes.Builder.class.getMethod("setSystemUsage", int.class)
                .invoke(attributes, USAGE_CALL_ASSISTANT);
        AudioTrack.Builder builder = new AudioTrack.Builder()
                .setAudioAttributes(attributes.build())
                .setAudioFormat(format(AudioFormat.CHANNEL_OUT_MONO))
                .setBufferSizeInBytes(CHUNK * 4);
        if (way == Speaking.REDIRECTED) {
            AudioTrack.Builder.class.getMethod("setCallRedirectionMode", int.class)
                    .invoke(builder, CALL_REDIRECT_PSTN);
        }
        AudioTrack track = builder.build();
        try {
            if (track.getState() != AudioTrack.STATE_INITIALIZED) throw new IllegalStateException("not initialized");
            track.play();
            if (track.getPlayState() != AudioTrack.PLAYSTATE_PLAYING) {
                throw new IllegalStateException("didn't start playing");
            }
        } catch (Exception e) {
            release(track);
            throw e;
        }
        return track;
    }

    private static AudioFormat format(int channels) {
        return new AudioFormat.Builder()
                .setSampleRate(RATE)
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setChannelMask(channels)
                .build();
    }

    // MARK: - System services (no Context in app_process)

    private static Object audioService() {
        try {
            IBinder binder = (IBinder) Class.forName("android.os.ServiceManager")
                    .getMethod("getService", String.class).invoke(null, "audio");
            return Class.forName("android.media.IAudioService$Stub")
                    .getMethod("asInterface", IBinder.class).invoke(null, binder);
        } catch (Exception e) {
            throw new IllegalStateException("audio service unavailable: " + e);
        }
    }

    private static int mode(Object audio) {
        try {
            return (Integer) audio.getClass().getMethod("getMode").invoke(audio);
        } catch (Exception e) {
            return -1;
        }
    }

    /** Whether the audio hardware has the telephony Rx/Tx devices redirected call audio needs. */
    private static boolean interceptable(Object audio) {
        try {
            return (Boolean) audio.getClass().getMethod("isPstnCallAudioInterceptable").invoke(audio);
        } catch (Exception e) {
            return false;
        }
    }

    private static void check() {
        boolean ok;
        try {
            ok = interceptable(audioService());
        } catch (Throwable t) {
            ok = false;
        }
        System.out.println(ok ? "interceptable" : "not-interceptable");
        System.out.flush();
        System.exit(0);
    }

    // MARK: - Helpers

    private static void refuse(OutputStream out, String why) {
        log("refused: " + why);
        try {
            out.write(("ERR " + why + "\n").getBytes(StandardCharsets.UTF_8));
            out.flush();
        } catch (IOException ignored) {
        }
    }

    static void release(AudioRecord record) {
        try { record.stop(); } catch (Throwable ignored) { }
        try { record.release(); } catch (Throwable ignored) { }
    }

    static void release(AudioTrack track) {
        try { track.stop(); } catch (Throwable ignored) { }
        try { track.release(); } catch (Throwable ignored) { }
    }

    private static void closeQuietly(LocalSocket socket) {
        try { socket.close(); } catch (IOException ignored) { }
    }

    private static void sleep(long ms) {
        try { Thread.sleep(ms); } catch (InterruptedException ignored) { }
    }

    static void log(String message) {
        System.err.println("call audio: " + message);
        System.err.flush();
    }
}
