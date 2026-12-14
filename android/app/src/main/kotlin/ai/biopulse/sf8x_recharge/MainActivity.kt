package ai.biopulse.sf8x_recharge

import android.nfc.NfcAdapter
import android.nfc.Tag
import android.nfc.tech.MifareClassic
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Native MIFARE Classic bridge.
 *
 * All crypto / key derivation lives on the server; this class is a dumb NFC
 * transport. It keeps the currently tapped tag connected and lets the Dart
 * layer authenticate+read and authenticate+write individual blocks.
 *
 * The original counter-only reset is enforced on BOTH sides: this bridge
 * permits only blocks 13, 16 and 17, preserving all other data and sector keys.
 */
class MainActivity : FlutterActivity(), NfcAdapter.ReaderCallback {

    private val methodChannel = "sf8x/mifare"
    private val eventChannel = "sf8x/mifare/events"
    private val feedback by lazy { FeedbackPlayer(this) }

    private var nfcAdapter: NfcAdapter? = null
    private var events: EventChannel.EventSink? = null

    // The currently connected tag. MIFARE IO is bound to this connection and
    // only valid while the tag physically rests on the reader.
    @Volatile private var mifare: MifareClassic? = null
    @Volatile private var uidHex: String? = null

    private val io = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, methodChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "nfcAvailable" -> result.success(
                        NfcAdapter.getDefaultAdapter(this)?.isEnabled == true)
                    "startSession" -> { startReader(); result.success(true) }
                    "stopSession" -> { stopReader(); result.success(true) }
                    "writeBlocks" -> writeBlocksAsync(
                        call.argument("ops"), call.argument("uid"), result)
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "sf8x/feedback")
            .setMethodCallHandler { call, result ->
                // Audio service failures must never escape into the NFC flow.
                try {
                    when (call.method) {
                        "play" -> feedback.play(call.argument<String>("cue") ?: "")
                        "setEnabled" -> feedback.setEnabled(call.argument<Boolean>("enabled") == true)
                        "stop" -> feedback.stop()
                        else -> { result.notImplemented(); return@setMethodCallHandler }
                    }
                    result.success(null)
                } catch (_: RuntimeException) {
                    result.success(null)
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventChannel)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(args: Any?, sink: EventChannel.EventSink?) { events = sink }
                override fun onCancel(args: Any?) { events = null }
            })
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        nfcAdapter = NfcAdapter.getDefaultAdapter(this)
    }

    // ---- reader lifecycle -------------------------------------------------
    private fun startReader() {
        val adapter = nfcAdapter ?: return
        val flags = NfcAdapter.FLAG_READER_NFC_A or
                NfcAdapter.FLAG_READER_SKIP_NDEF_CHECK or
                // Use our post-read cue, not the system's pre-read discovery beep.
                NfcAdapter.FLAG_READER_NO_PLATFORM_SOUNDS
        adapter.enableReaderMode(this, this, flags, null)
    }

    private fun stopReader() {
        nfcAdapter?.disableReaderMode(this)
        closeTag()
    }

    private fun closeTag() {
        try { mifare?.close() } catch (_: Exception) {}
        mifare = null
        uidHex = null
    }

    override fun onPause() {
        feedback.setForeground(false)
        super.onPause()
        // Reader mode must be released when not in the foreground.
        stopReader()
    }

    override fun onResume() {
        super.onResume()
        feedback.setForeground(true)
    }

    override fun onDestroy() {
        feedback.release()
        io.shutdown()
        super.onDestroy()
    }

    // ---- tag discovery (background thread) --------------------------------
    override fun onTagDiscovered(tag: Tag) {
        closeTag()
        val techs = tag.techList.joinToString(", ")
        val mc = MifareClassic.get(tag)
        if (mc == null) {
            // This phone's NFC chip can't do MIFARE Classic, or the tag isn't
            // one. Report the tech list so the cause is unambiguous.
            emit(mapOf("event" to "incompatible",
                "message" to "tag is not MIFARE Classic (techs: $techs)"))
            return
        }
        try {
            mc.connect()
            mc.timeout = 2000
            mifare = mc
            uidHex = tag.id.toHex()
            emit(mapOf(
                "event" to "connected",
                "uid" to uidHex,
                "sectorCount" to mc.sectorCount,
                "blockCount" to mc.blockCount))
        } catch (e: Exception) {
            closeTag()
            emit(mapOf("event" to "error", "message" to (e.message ?: "connect failed")))
        }
    }

    private fun emit(data: Map<String, Any?>) {
        runOnUiThread { events?.success(data) }
    }

    // ---- write: only data blocks, with read-back verify -------------------
    @Suppress("UNCHECKED_CAST")
    private fun writeBlocksAsync(
        ops: List<Map<String, Any>>?,
        expectedUid: String?,
        result: MethodChannel.Result,
    ) {
        val mc = mifare
        if (mc == null || ops == null) {
            result.error("NO_TAG", "no tag connected", null); return
        }
        // Check the whole plan before writing anything, including mixed plans.
        if (ops.size != 3 || ops.map { it["block"] }.distinct().size != ops.size ||
            ops.any { it["block"] !in setOf(13, 16, 17) }) {
            result.error("PROTECTED", "counter reset permits only blocks 13, 16 and 17", null)
            return
        }
        if (ops.any { (it["key_a_hex"] as? String)?.matches(Regex("[0-9A-Fa-f]{12}")) != true ||
                     (it["data_hex"] as? String)?.matches(Regex("[0-9A-Fa-f]{32}")) != true }) {
            result.error("DATA", "Invalid reset data", null); return
        }
        io.execute {
            try {
                val written = ArrayList<Map<String, Any>>()
                for (op in ops) {
                    if (mc !== mifare || expectedUid == null || mc.tag.id.toHex() != expectedUid) {
                        reply(result) { it.error("TAG_CHANGED", "Card changed; scan again", null) }
                        return@execute
                    }
                    val block = (op["block"] as Number).toInt()
                    // Hard brick-safety guard, independent of the server plan.
                    if (block !in setOf(13, 16, 17)) {
                        reply(result) { it.error("PROTECTED",
                            "refusing to write protected block $block", block) }
                        return@execute
                    }
                    val keyA = op["key_a_hex"] as String
                    val data = (op["data_hex"] as String).fromHex()
                    if (data.size != 16) {
                        reply(result) { it.error("DATA", "block $block not 16 bytes", block) }
                        return@execute
                    }
                    val sector = mc.blockToSector(block)
                    if (!authSector(mc, sector, listOf(keyA))) {
                        reply(result) { it.error("AUTH", "sector $sector auth failed", sector) }
                        return@execute
                    }
                    mc.writeBlock(block, data)
                    // read-back immediately
                    val back = mc.readBlock(block).toHex()
                    val ok = back.equals(op["data_hex"] as String, ignoreCase = true)
                    written.add(mapOf("block" to block, "ok" to ok, "readback" to back))
                    if (!ok) {
                        reply(result) { it.success(mapOf(
                            "allOk" to false, "results" to written)) }
                        return@execute
                    }
                }
                reply(result) { it.success(mapOf("allOk" to true, "results" to written)) }
            } catch (e: Exception) {
                reply(result) { it.error("IO", e.message ?: "write failed", null) }
            }
        }
    }

    private fun authSector(mc: MifareClassic, sector: Int, candidatesHex: List<String>): Boolean {
        for (hex in candidatesHex) {
            try {
                if (mc.authenticateSectorWithKeyA(sector, hex.fromHex())) return true
            } catch (_: Exception) { /* try next candidate */ }
        }
        return false
    }

    private fun reply(result: MethodChannel.Result, block: (MethodChannel.Result) -> Unit) {
        runOnUiThread { block(result) }
    }

    // ---- hex helpers ------------------------------------------------------
    private fun ByteArray.toHex(): String {
        val sb = StringBuilder(size * 2)
        for (b in this) sb.append("%02X".format(b.toInt() and 0xFF))
        return sb.toString()
    }

    private fun String.fromHex(): ByteArray {
        val clean = this.trim()
        val out = ByteArray(clean.length / 2)
        for (i in out.indices) {
            out[i] = ((Character.digit(clean[i * 2], 16) shl 4) +
                    Character.digit(clean[i * 2 + 1], 16)).toByte()
        }
        return out
    }
}
