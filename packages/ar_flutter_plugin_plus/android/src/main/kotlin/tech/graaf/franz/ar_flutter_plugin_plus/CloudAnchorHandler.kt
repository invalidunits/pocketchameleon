package tech.graaf.franz.ar_flutter_plugin_plus

import android.os.Handler
import android.os.Looper
import com.google.ar.core.Anchor
import com.google.ar.core.Anchor.CloudAnchorState
import com.google.ar.core.Session

// Class for handling logic regarding the Google Cloud Anchor API.
//
// Patched for PocketChameleon: the original called the deprecated
// hostCloudAnchorWithTtl/resolveCloudAnchor and waited for the anchor to show
// up in Frame.updatedAnchors. That check ran on the UI thread against whatever
// frame the GL thread had last produced, so it could skip the one frame in
// which the task finished and then wait forever ("stuck on hosting"). The async
// API below calls back once with the result instead.
internal class CloudAnchorHandler( arSession: Session ) {

    // Listener that can be attached to hosting or resolving processes
    interface CloudAnchorListener {
        // Callback to invoke when a cloud anchor task finishes.
        // anchor: the local anchor (host: the one that was hosted; resolve: the new one, or null).
        fun onCloudTaskComplete(anchorName: String?, anchor: Anchor?, cloudAnchorId: String?, state: CloudAnchorState)
    }

    private val session: Session = arSession
    private val mainHandler = Handler(Looper.getMainLooper())

    // Listeners stop firing after clearListeners() (e.g. when the view is disposed).
    @Volatile
    private var generation = 0

    fun hostCloudAnchor(anchorName: String, anchor: Anchor?, listener: CloudAnchorListener?) {
        hostCloudAnchorWithTtl(anchorName, anchor, listener, 1)
    }

    fun hostCloudAnchorWithTtl(anchorName: String, anchor: Anchor?, listener: CloudAnchorListener?, ttl: Int) {
        if (anchor == null) {
            listener?.onCloudTaskComplete(anchorName, null, null, CloudAnchorState.ERROR_INTERNAL)
            return
        }
        val gen = generation
        session.hostCloudAnchorAsync(anchor, ttl.coerceAtLeast(1)) { cloudAnchorId, state ->
            deliver(gen) { listener?.onCloudTaskComplete(anchorName, anchor, cloudAnchorId, state) }
        }
    }

    fun resolveCloudAnchor(anchorId: String?, listener: CloudAnchorListener?) {
        if (anchorId.isNullOrEmpty()) {
            listener?.onCloudTaskComplete(null, null, anchorId, CloudAnchorState.ERROR_CLOUD_ID_NOT_FOUND)
            return
        }
        val gen = generation
        session.resolveCloudAnchorAsync(anchorId) { anchor, state ->
            deliver(gen) { listener?.onCloudTaskComplete(null, anchor, anchorId, state) }
        }
    }

    private fun deliver(gen: Int, block: () -> Unit) {
        // Flutter method channels must be used on the main thread.
        mainHandler.post { if (gen == generation) block() }
    }

    // Remove all listeners
    fun clearListeners() {
        generation++
    }

}
