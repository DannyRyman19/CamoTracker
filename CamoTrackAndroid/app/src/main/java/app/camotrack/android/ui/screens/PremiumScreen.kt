package app.camotrack.android.ui.screens

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.ui.draw.clip
import app.camotrack.android.ui.borderedCard
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.camotrack.android.AppState
import app.camotrack.android.i18n.L
import app.camotrack.android.services.Premium
import app.camotrack.android.services.lockScreenState
import app.camotrack.android.ui.Ink
import app.camotrack.android.ui.LocalPalette
import app.camotrack.android.ui.ModeColors
import app.camotrack.android.ui.displayStyle
import app.camotrack.android.ui.isAccessibilityFontSize
import app.camotrack.android.ui.readableInset
import kotlinx.coroutines.launch

fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}

/**
 * Premium (iOS PremiumView): what it gets you, yearly and lifetime, restore
 * and the links Play asks for beside a subscription. A Premium player gets
 * their plan, thanks and Manage subscription instead. Not yet Premium: a
 * Get Premium bar stays at the bottom (it scrolls to the options), and the
 * way out is "Not now" under the options rather than the back arrow.
 */
@Composable
fun PremiumScreen(embedded: Boolean = false) {
    val palette = LocalPalette.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var notice by remember { mutableStateOf<Premium.Notice?>(null) }
    var restoring by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { Premium.loadProducts() }
    val red = ModeColors.dmz
    val scroll = rememberScrollState()
    var optionsAt by remember { mutableStateOf(0) }
    // The plan being bought and whether from the sticky button: a spinner shows there until the store answers
    var buying by remember { mutableStateOf<Pair<String, Boolean>?>(null) }

    // `embedded`: a page of the first-run walkthrough, whose Next and Skip move on
    Column(if (embedded) Modifier.fillMaxSize() else Modifier.fillMaxSize().background(palette.background).statusBarsPadding()) {
        if (embedded) {
            // no bar: the walkthrough has its own
        } else if (Premium.isPremium) {
            Row(Modifier.fillMaxWidth().padding(4.dp), verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = { AppState.pop() }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, L("mw4.ui.done"), tint = Ink.text) }
            }
        } else {
            Spacer(Modifier.height(16.dp))
        }
        Column(Modifier.weight(1f).verticalScroll(scroll).padding(horizontal = readableInset()).padding(horizontal = 20.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            if (Premium.isPremium) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(L("ct.premium.you_have"), style = displayStyle(26.sp), color = Ink.text)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Filled.Verified, null, tint = ModeColors.dmzText, modifier = Modifier.size(20.dp))
                        Spacer(Modifier.width(6.dp))
                        Text(Premium.plan?.line ?: L("ct.premium.plan.unknown"), color = ModeColors.dmzText, fontWeight = FontWeight.SemiBold)
                    }
                    Text(L("ct.premium.thanks"), color = Ink.muted, fontSize = 14.sp)
                }
            } else {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(L("mw4.ui.premium.title"), style = displayStyle(26.sp), color = Ink.text)
                    Text(L("mw4.ui.premium.subtitle"), color = Ink.muted, fontSize = 14.sp)
                }
            }
            LockScreenShowcase()
            IconsShowcase()
            PinsShowcase()
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Perk(Icons.Filled.Block, "mw4.ui.premium.perk_ads", red)
                Perk(Icons.Filled.CameraAlt, "mw4.ui.premium.perk_scans", red)
                Perk(Icons.Filled.Tune, "mw4.ui.premium.perk_customise", red)
                Perk(Icons.Filled.Sync, "mw4.ui.premium.perk_sync", red)
                Perk(Icons.Filled.Lightbulb, "ct.premium.perk_suggestions", red)
                Perk(Icons.Filled.Favorite, "mw4.ui.premium.perk_support", red)
            }

            if (Premium.isPremium) {
                if (Premium.isSubscriber) {
                    OutlinedButton(onClick = {
                        context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(
                            "https://play.google.com/store/account/subscriptions?sku=${Premium.YEARLY}&package=${context.packageName}")))
                    }, Modifier.fillMaxWidth()) { Text(L("ct.premium.manage"), color = ModeColors.dmzText) }
                }
            } else if (Premium.offersFake) {
                Spacer(Modifier.height(0.dp).onGloballyPositioned { optionsAt = it.positionInParent().y.toInt() })
                Option(yearly = true, price = "£2.99" + L("mw4.ui.premium.per_year") + " (test)", red) { Premium.fakeBuy(); if (!embedded) AppState.pop() }
                Option(yearly = false, price = "£9.99 (test)", red) { Premium.fakeBuy(); if (!embedded) AppState.pop() }
                Text("Debug build: test purchases, nothing is charged.", color = Ink.muted, fontSize = 11.sp,
                     modifier = Modifier.fillMaxWidth(), textAlign = TextAlign.Center)
            } else if (Premium.products.isEmpty() && Premium.loadFailed) {
                Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(L("mw4.ui.premium.load_failed"), color = Ink.muted, fontSize = 14.sp, textAlign = TextAlign.Center)
                    TextButton(onClick = { scope.launch { Premium.loadProducts() } }) { Text(L("mw4.ui.premium.retry"), color = ModeColors.dmzText) }
                }
            } else if (Premium.products.isEmpty()) {
                Box(Modifier.fillMaxWidth().padding(20.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = red) }
            } else {
                Spacer(Modifier.height(0.dp).onGloballyPositioned { optionsAt = it.positionInParent().y.toInt() })
                Premium.products.sortedBy { it.productId != Premium.YEARLY }.forEach { product ->
                    val yearly = product.productId == Premium.YEARLY
                    val price = Premium.price(product.productId).orEmpty() + if (yearly) L("mw4.ui.premium.per_year") else ""
                    Option(yearly, price, red, enabled = !Premium.purchasing && buying == null,
                           loading = buying == (product.productId to false)) {
                        val activity = context.findActivity() ?: return@Option
                        buying = product.productId to false
                        scope.launch { try { notice = Premium.buy(activity, product) } finally { buying = null } }
                    }
                }
            }

            if (!Premium.isPremium && !embedded) {
                TextButton(onClick = { AppState.pop() }, modifier = Modifier.fillMaxWidth()) {
                    Text(L("ct.premium.not_now"), color = Ink.muted, fontWeight = FontWeight.SemiBold)
                }
            }
            TextButton(onClick = {
                restoring = true
                scope.launch { notice = Premium.restore(); restoring = false }
            }, enabled = !restoring, modifier = Modifier.fillMaxWidth()) {
                if (restoring) CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                Text(L("mw4.ui.premium.restore"), color = ModeColors.dmzText, fontWeight = FontWeight.SemiBold)
            }
            if (Premium.isPremium && Premium.offersFake) {
                TextButton(onClick = { Premium.resetFake() }, modifier = Modifier.fillMaxWidth()) {
                    Text("Reset test purchase (debug)", color = ModeColors.dmzText)
                }
            }
            if (!Premium.isPremium) {
                Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(L("ct.android.premium.legal"), color = Ink.muted, fontSize = 11.sp, textAlign = TextAlign.Center)
                    Text(L("mw4.ui.premium.privacy"), color = Ink.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
                         modifier = Modifier.clickable {
                             context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://camo-track.app/privacy-policy")))
                         })
                }
            }
            Spacer(Modifier.height(24.dp))
        }
        if (!Premium.isPremium && !embedded) {
            val yearly = Premium.price(Premium.YEARLY) ?: if (Premium.offersFake) "£2.99" else null
            Box(Modifier.fillMaxWidth().background(palette.background).navigationBarsPadding()
                .padding(horizontal = readableInset()).padding(horizontal = 20.dp, vertical = 8.dp)) {
                // Scrolled to the options (by the button or by hand): it buys the yearly plan, the highlighted one
                val yearlyProduct = Premium.products.firstOrNull { it.productId == Premium.YEARLY }
                val atOptions = yearlyProduct != null && optionsAt > 0 && scroll.value >= minOf(optionsAt, scroll.maxValue) - 40
                Column(Modifier.fillMaxWidth().heightIn(min = 52.dp).background(red, RoundedCornerShape(14.dp))
                    .clickable(enabled = !Premium.purchasing && buying == null) {
                        val activity = context.findActivity()
                        if (atOptions && yearlyProduct != null && activity != null) {
                            buying = yearlyProduct.productId to true
                            scope.launch { try { notice = Premium.buy(activity, yearlyProduct) } finally { buying = null } }
                        }
                        else scope.launch { scroll.animateScrollTo(optionsAt) }
                    }.padding(vertical = 10.dp),
                    horizontalAlignment = Alignment.CenterHorizontally) {
                    if (buying?.second == true) CircularProgressIndicator(Modifier.size(20.dp), color = Color.White, strokeWidth = 2.dp)
                    else Text(L("ct.premium.get"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 16.sp)
                    if (yearly != null) Text(
                        if (atOptions) L("mw4.ui.premium.yearly") + " · " + yearly + L("mw4.ui.premium.per_year")
                        else L("ct.premium.from", yearly + L("mw4.ui.premium.per_year")),
                        color = Color.White.copy(alpha = 0.85f), fontSize = 12.sp)
                }
            }
        }
    }

    notice?.let { n ->
        AlertDialog(
            onDismissRequest = { notice = null },
            confirmButton = {
                TextButton(onClick = {
                    notice = null
                    if (!embedded && (n == Premium.Notice.Purchased || n == Premium.Notice.Restored)) AppState.pop()
                }) { Text(L("mw4.ui.done")) }
            },
            title = { Text(n.title) }, text = { Text(n.message) },
        )
    }
}

@Composable
private fun Perk(icon: ImageVector, key: String, color: Color) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(30.dp).background(color, CircleShape), contentAlignment = Alignment.Center) {
            Icon(icon, null, tint = Color.White, modifier = Modifier.size(16.dp))
        }
        Spacer(Modifier.width(12.dp))
        Text(L(key), color = Ink.text, fontSize = 14.sp)
    }
}

@Composable
private fun Option(yearly: Boolean, price: String, red: Color, enabled: Boolean = true, loading: Boolean = false, onClick: () -> Unit) {
    val palette = LocalPalette.current
    val ink = if (yearly) Color.White else Ink.text
    val modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).background(if (yearly) red else palette.surface, RoundedCornerShape(12.dp))
        .clickable(enabled = enabled, onClick = onClick).padding(14.dp)
    val title: @Composable () -> Unit = {
        Text(L(if (yearly) "mw4.ui.premium.yearly" else "mw4.ui.premium.lifetime"), color = ink, fontWeight = FontWeight.SemiBold)
        Text(L(if (yearly) "mw4.ui.premium.yearly_hint" else "mw4.ui.premium.lifetime_hint"), color = ink.copy(alpha = 0.8f), fontSize = 12.sp)
    }
    val priceText: @Composable () -> Unit = {
        if (loading) CircularProgressIndicator(Modifier.size(20.dp), color = ink, strokeWidth = 2.dp)
        else Text(price, color = ink, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace, fontSize = 16.sp)
    }
    // The price under the plan at the largest text sizes: beside it, it
    // squeezed "Yearly" to a letter a line
    if (isAccessibilityFontSize()) {
        Column(modifier, verticalArrangement = Arrangement.spacedBy(6.dp)) { title(); priceText() }
    } else {
        Row(modifier, verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) { title() }
            Spacer(Modifier.width(10.dp))
            priceText()
        }
    }
}

/** A showcase card (iOS PromoCard): title with its symbol, a line on what it is, then the picture. */
@Composable
private fun PromoCard(title: String, body: String, icon: ImageVector, accent: Color, picture: @Composable () -> Unit) {
    Column(Modifier.fillMaxWidth().borderedCard(cornerRadius = 16.dp, accent = accent).padding(14.dp),
           verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, null, tint = accent, modifier = Modifier.size(20.dp))
            Spacer(Modifier.width(8.dp))
            Text(title, style = displayStyle(20.sp), color = Ink.text)
        }
        Text(body, color = Ink.muted, fontSize = 14.sp)
        picture()
    }
}

/** "Camo app icons": every unlockable launcher icon in a row (iOS AppIconsPromo). */
@Composable
private fun IconsShowcase() {
    val t = app.camotrack.android.AppState.tracker
    PromoCard(L("ct.premium.icons.title"), L("ct.premium.icons.body"), Icons.Filled.AppShortcut, app.camotrack.android.ui.ModeColors.gold) {
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            app.camotrack.android.services.AppIconChoice.entries.filter { it != app.camotrack.android.services.AppIconChoice.STANDARD }.forEach { choice ->
                Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.width(64.dp)) {
                    androidx.compose.foundation.Image(androidx.compose.ui.res.painterResource(choice.preview), null,
                        Modifier.size(56.dp).clip(RoundedCornerShape(13.dp)))
                    Spacer(Modifier.height(5.dp))
                    Text(choice.title(t), color = Ink.muted, fontSize = 10.sp, fontWeight = FontWeight.SemiBold, maxLines = 1,
                         overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                }
            }
        }
    }
}

/** "Pin up to 5 guns": the pinned guns (padded to five) with camos and next camo (iOS PinsPromo). */
@Composable
private fun PinsShowcase() {
    val t = app.camotrack.android.AppState.tracker
    val mode = app.camotrack.android.AppState.mode
    val accent = Color(t.modeAccent(mode))
    val ids = remember(t.pinnedWeaponIds) {
        val list = t.pinnedWeaponIds.take(5).toMutableList()
        for (w in t.allWeapons) { if (list.size >= 5) break; if (w.weaponId !in list) list += w.weaponId }
        list
    }
    PromoCard(L("ct.premium.pins.title"), L("ct.premium.pins.body"), Icons.Filled.PushPin, accent) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            ids.mapNotNull { t.weapon(it) }.forEach { weapon ->
                val counts = t.camoCounts(weapon.weaponId, mode)
                val next = t.camos(weapon.weaponId, mode).flatMap(t::leafItems).firstOrNull { !t.isCamoComplete(mode, weapon.weaponId, it) }
                Row(Modifier.fillMaxWidth().background(LocalPalette.current.surface, RoundedCornerShape(10.dp)).padding(horizontal = 10.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Filled.PushPin, null, tint = accent, modifier = Modifier.size(12.dp))
                    Spacer(Modifier.width(8.dp))
                    coil.compose.AsyncImage(model = weapon.imageURL, contentDescription = null,
                        contentScale = androidx.compose.ui.layout.ContentScale.Fit, modifier = Modifier.width(64.dp).height(30.dp))
                    Spacer(Modifier.width(10.dp))
                    Column(Modifier.weight(1f)) {
                        Text(weapon.name.resolved(), style = displayStyle(14.sp), color = Ink.text, maxLines = 1)
                        next?.let { Text(it.name.resolved(), color = Ink.muted, fontSize = 11.sp, maxLines = 1) }
                    }
                    Text("${counts.done}/${counts.total}", color = accent, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace, fontSize = 12.sp)
                }
            }
        }
    }
}

/**
 * "Challenges on your lock screen" (iOS LockScreenPromo): a slice of a lock
 * screen, the clock then the notification as it would show, drawn with the
 * player's own weapon (a made-up one until they have one).
 */
@Composable
private fun LockScreenShowcase() {
    val t = AppState.tracker
    val revision = AppState.revision
    val state = remember(revision) {
        runCatching { t.lockScreenState(app.camotrack.android.services.LockScreen) }.getOrNull()?.takeIf { !it.isMastery }
    } ?: sampleLockState
    val accent = Color(state.accent)
    val first = state.challenges.firstOrNull()
    PromoCard(L("ct.premium.live.title"), L("ct.premium.live.body"), Icons.Filled.Lock, accent) {
        Column(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(
                androidx.compose.ui.graphics.Brush.verticalGradient(listOf(accent.copy(alpha = 0.55f), Color(0xFF14121F), Color.Black))
            ).padding(horizontal = 10.dp, vertical = 14.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            val now = remember { java.time.LocalTime.now() }
            Text(java.time.format.DateTimeFormatter.ofPattern(if (android.text.format.DateFormat.is24HourFormat(LocalContext.current)) "HH:mm" else "h:mm").format(now),
                color = Color.White.copy(alpha = 0.92f), fontSize = 52.sp, fontWeight = FontWeight.Light)
            Spacer(Modifier.height(12.dp))
            // The notification, in the system's dark look
            Column(Modifier.fillMaxWidth().background(Color(0xFF2A2830), RoundedCornerShape(20.dp)).padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(18.dp).background(accent, CircleShape))
                    Spacer(Modifier.width(6.dp))
                    Text("Camo Track · ${state.weaponName} · ${state.camosDone}/${state.camosTotal} ${L("mw4.ui.section.camos")}",
                         color = Color.White.copy(alpha = 0.7f), fontSize = 11.sp, maxLines = 1)
                }
                // As the notification has it: the challenge and its count, then what to do
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text((first?.name ?: state.weaponName) + (first?.takeIf { it.total > 1 }?.let { " ${it.done}/${it.total}" } ?: ""),
                             color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 15.sp, maxLines = 1)
                        first?.detail?.takeIf { it.isNotEmpty() }?.let {
                            Text(it, color = Color.White.copy(alpha = 0.75f), fontSize = 13.sp, maxLines = 2,
                                 overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                        }
                    }
                    if (state.weaponImage != null) {
                        Spacer(Modifier.width(8.dp))
                        coil.compose.AsyncImage(model = state.weaponImage, contentDescription = null,
                            contentScale = androidx.compose.ui.layout.ContentScale.Fit, modifier = Modifier.width(72.dp).height(40.dp))
                    }
                }
                if (first != null && first.total > 1) {
                    // As Android 16 draws it: the camo's swatch rides the bar, the next one waits at its end
                    val fraction = (first.done.toFloat() / first.total).coerceIn(0f, 1f)
                    val next = state.challenges.getOrNull(1)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        BoxWithConstraints(Modifier.weight(1f).height(26.dp)) {
                            val swatch = 26.dp
                            val travel = maxWidth - swatch
                            Box(Modifier.align(Alignment.CenterStart).fillMaxWidth().height(4.dp).clip(CircleShape).background(accent.copy(alpha = 0.3f)))
                            Box(Modifier.align(Alignment.CenterStart).width(travel * fraction + swatch / 2).height(4.dp).clip(CircleShape).background(accent))
                            Swatch(first.image, accent, Modifier.offset(x = travel * fraction).size(swatch))
                        }
                        Spacer(Modifier.width(6.dp))
                        Swatch(next?.image, accent.copy(alpha = 0.5f), Modifier.size(26.dp))
                    }
                }
                if (first != null && !first.locked) {
                    Text(L("widget.live.done_button"), color = accent, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                }
            }
        }
    }
}

private val sampleLockState = app.camotrack.android.services.LockScreen.State(
    weaponId = 0, weaponName = "JAK 12", category = "Shotguns", modeName = "Multiplayer", mode = "multiplayer",
    accent = 0xFFE0457B.toInt(), camosDone = 9, camosTotal = 15, weaponImage = null,
    challenges = listOf(
        app.camotrack.android.services.LockScreen.Challenge("LowTac", "Get 40 Player Kills while Sliding", 26, 40),
        app.camotrack.android.services.LockScreen.Challenge("Gold", "", 0, 1),
    ),
    link = "",
)

/** A camo's swatch in a circle, or a plain dot of [fallback] without a picture. */
@Composable
private fun Swatch(url: String?, fallback: Color, modifier: Modifier) {
    if (url == null) Box(modifier.clip(CircleShape).background(fallback))
    else coil.compose.AsyncImage(model = url, contentDescription = null,
        contentScale = androidx.compose.ui.layout.ContentScale.Crop, modifier = modifier.clip(CircleShape).background(fallback))
}
