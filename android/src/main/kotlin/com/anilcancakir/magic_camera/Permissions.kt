package com.anilcancakir.magic_camera

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Process
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry

internal enum class PermissionKind(
    val permission: String,
    val request: Int,
) {
    CAMERA(Manifest.permission.CAMERA, 21076),
    MICROPHONE(Manifest.permission.RECORD_AUDIO, 21077),
}

/** Asks the person, one question at a time: Android cancels a second one. */
internal class Permissions(
    private val context: Context,
) : PluginRegistry.RequestPermissionsResultListener {
    private class Question(
        val kind: PermissionKind,
        val onAnswer: (String) -> Unit,
    )

    private val refused = context.getSharedPreferences("magic_camera", Context.MODE_PRIVATE)

    /** The first one is on the screen. */
    private val questions = ArrayDeque<Question>()

    var activity: ActivityPluginBinding? = null
        set(binding) {
            field?.removeRequestPermissionsResultListener(this)
            field = binding
            binding?.addRequestPermissionsResultListener(this)
        }

    fun isGranted(kind: PermissionKind): Boolean =
        context.checkPermission(kind.permission, Process.myPid(), Process.myUid()) ==
            PackageManager.PERMISSION_GRANTED

    fun status(kind: PermissionKind): String =
        when {
            isGranted(kind) -> "granted"
            // Android does not tell a refusal from a question never asked.
            refused.getBoolean(kind.name, false) -> "denied"
            else -> "undetermined"
        }

    /** Answers with the [status] after the question. */
    fun ask(
        kind: PermissionKind,
        onAnswer: (String) -> Unit,
    ) {
        if (isGranted(kind) || activity == null) return onAnswer(status(kind))

        questions += Question(kind, onAnswer)
        if (questions.size == 1) askNext()
    }

    private fun askNext() {
        val kind = questions.firstOrNull()?.kind ?: return
        val host = activity?.activity ?: return cancel()

        host.requestPermissions(arrayOf(kind.permission), kind.request)
    }

    /** Answers every question that waits, for no activity can put it any more. */
    fun cancel() {
        val waiting = questions.toList()
        questions.clear()
        waiting.forEach { it.onAnswer(status(it.kind)) }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        val question = questions.firstOrNull()?.takeIf { it.kind.request == requestCode } ?: return false

        // No answer at all is a question that was cancelled, not a refusal. A grant
        // may run out, and is then no refusal either.
        if (grantResults.isNotEmpty()) {
            val isRefused = grantResults.first() != PackageManager.PERMISSION_GRANTED
            refused.edit().putBoolean(question.kind.name, isRefused).apply()
        }
        questions.removeFirst()
        question.onAnswer(status(question.kind))
        askNext()

        return true
    }
}
