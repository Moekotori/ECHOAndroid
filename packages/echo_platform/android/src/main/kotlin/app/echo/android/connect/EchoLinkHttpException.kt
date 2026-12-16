package app.echo.android.connect

import java.io.IOException

// The pinned cast policy also references the legacy client's HTTP exception.
// Keep that small type available without importing the old connection stack.
internal class EchoLinkHttpException(message: String, val statusCode: Int? = null) : IOException(message)
