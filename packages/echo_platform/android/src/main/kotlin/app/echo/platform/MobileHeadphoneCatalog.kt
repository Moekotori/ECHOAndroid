package app.echo.platform

import android.content.Context
import app.echo.android.data.AutoEqHeadphoneCorrectionRepository
import app.echo.android.data.OpraHeadphoneCorrectionRepository
import app.echo.android.model.playback.EchoHeadphoneCorrectionSettings
import app.echo.android.model.playback.OpraHeadphoneCorrectionPreset
import io.flutter.plugin.common.MethodCall
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

internal class MobileHeadphoneCatalog(context: Context) {
    private val autoEq = AutoEqHeadphoneCorrectionRepository(context)
    private val opra by lazy { OpraHeadphoneCorrectionRepository(context) }

    suspend fun search(call: MethodCall): Map<String, Any> = withContext(Dispatchers.Default) {
        val query = call.argument<String>("query").orEmpty().trim().take(128)
        val brandId = call.argument<String>("brandId")
        require(brandId == null || brandId.length in 1..256)
        val source = call.argument<String>("source")
        val result = when (source) {
            "autoeq" -> autoEq.search(query, brandId)
            "opra" -> opra.search(query, refresh = call.argument<Boolean>("refresh") == true, vendorId = brandId)
            else -> throw IllegalArgumentException("Unknown headphone catalog")
        }.getOrThrow()

        mapOf(
            "cacheFallback" to (result.status.source == "cache-fallback"),
            "brands" to result.brands.map { brand ->
                mapOf("id" to brand.id, "name" to brand.name, "productCount" to brand.productCount)
            },
            "products" to result.products.mapNotNull { product ->
                val model = if (product.productName.equals(product.vendorName, ignoreCase = true) ||
                    product.productName.startsWith("${product.vendorName} ", ignoreCase = true)
                ) product.productName else "${product.vendorName} ${product.productName}"
                val presets = product.presets.mapNotNull { it.toWire(source == "opra", model) }
                if (presets.isEmpty()) null else mapOf(
                    "id" to product.productId,
                    "name" to product.productName,
                    "brand" to product.vendorName,
                    "subtype" to product.subtype,
                    "presets" to presets,
                )
            },
        )
    }

    suspend fun legacyAutoEqCorrection(model: String, id: String): EchoHeadphoneCorrectionSettings {
        require(model.length in 1..128)
        val preset = autoEq.search(model).getOrThrow().products
            .asSequence().flatMap { it.presets.asSequence() }
            .firstOrNull { it.eqId == id } ?: error("Headphone profile unavailable")
        return EchoHeadphoneCorrectionSettings.fromPreset(preset)
    }

    private fun OpraHeadphoneCorrectionPreset.toWire(fromOpra: Boolean, model: String): Map<String, Any?>? {
        val configuration = MobileHeadphoneCorrectionCodec.encode(this) ?: return null
        return mapOf(
            "id" to if (fromOpra) "opra:$eqId" else eqId,
            "model" to model,
            "author" to author,
            "details" to details,
            "sourceUrl" to sourceUrl,
            "preampDb" to preampDb,
            "filterCount" to bands.size,
            "configuration" to configuration,
        )
    }
}
