package expo.modules.bbplayernative

import java.io.ByteArrayOutputStream
import java.net.URI
import java.net.URL
import javax.net.ssl.HttpsURLConnection

/** Separate from LAN pinning: verifies the system trust chain and HTTPS hostname. */
internal object CloudSyncClient {
    private const val MAX_BODY = 2 * 1024 * 1024
    private val uuid = Regex("[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}")
    private val token = Regex("[A-Za-z0-9_-]{43,128}")

    fun request(endpoint: String, device: String, bearer: String, body: String): String {
        val origin = URI(endpoint)
        require(origin.scheme == "https" && origin.host != null && origin.userInfo == null &&
            origin.rawQuery == null && origin.rawFragment == null &&
            (origin.rawPath.isNullOrEmpty() || origin.rawPath == "/") &&
            (origin.port == -1 || origin.port in 1..65535)) { "Invalid cloud sync origin" }
        require(uuid.matches(device) && token.matches(bearer)) { "Invalid cloud sync profile" }
        val data = body.toByteArray(Charsets.UTF_8)
        require(data.size <= MAX_BODY) { "Cloud sync request too large" }
        val connection = URL("https", origin.host, origin.port, "/v1/cloud/sync").openConnection() as HttpsURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.connectTimeout = 15_000
            connection.readTimeout = 60_000
            connection.useCaches = false
            connection.requestMethod = "POST"
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json")
            connection.setRequestProperty("Accept", "application/json")
            connection.setRequestProperty("Cache-Control", "no-store")
            connection.setRequestProperty("Authorization", "Bearer $bearer")
            connection.setRequestProperty("X-BBPlayer-Device", device)
            connection.setFixedLengthStreamingMode(data.size)
            connection.outputStream.use { it.write(data) }
            val status = connection.responseCode
            require(status == 200) { "Cloud sync server rejected request ($status)" }
            require(connection.contentLengthLong <= MAX_BODY) { "Cloud sync response too large" }
            return connection.inputStream.use { input ->
                val output = ByteArrayOutputStream()
                val buffer = ByteArray(8192)
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    require(output.size() + count <= MAX_BODY) { "Cloud sync response too large" }
                    output.write(buffer, 0, count)
                }
                output.toString(Charsets.UTF_8.name())
            }
        } finally { connection.disconnect() }
    }
}
