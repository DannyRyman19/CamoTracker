package app.camotrack.android.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import app.camotrack.android.AppState
import app.camotrack.android.Route
import app.camotrack.android.core.TabLayout
import app.camotrack.android.i18n.L
import app.camotrack.android.services.Premium
import app.camotrack.android.ui.*

/** A section the tab can show: its id, name and icon. */
data class LayoutItem(val id: String, val title: String, val icon: Painter)

/** The tab's saved layout, read so the tab redraws when the sheet changes it. */
@Composable
fun tabLayout(tab: TabLayout.Tab): TabLayout {
    val order by Prefs.string(TabLayout.orderKey(tab), "")
    val hidden by Prefs.string(TabLayout.hiddenKey(tab), "")
    return TabLayout(order, hidden)
}

/** The top bar button that opens the layout editor. */
@Composable
fun LayoutButton(onClick: () -> Unit) {
    IconButton(onClick = onClick) {
        Icon(Icons.Filled.Tune, L("ct.layout.title"), tint = MaterialTheme.colorScheme.primary)
    }
}

/**
 * Show, hide and reorder a tab's sections, as Customise does for the Weapons
 * tab (iOS TabLayoutSheet). Free players see it locked, with a way into Premium.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TabLayoutSheet(tab: TabLayout.Tab, items: List<LayoutItem>, accent: Color, dismiss: () -> Unit) {
    var order by Prefs.string(TabLayout.orderKey(tab), "")
    var hidden by Prefs.string(TabLayout.hiddenKey(tab), "")
    val layout = TabLayout(order, hidden)
    val byId = items.associateBy { it.id }
    val rows = layout.arranged(items.map { it.id }).mapNotNull { byId[it] }
    val ids = rows.map { it.id }
    val locked = !Premium.isPremium
    val switchColors = SwitchDefaults.colors(
        checkedTrackColor = accent, checkedThumbColor = Color.White,
        disabledCheckedTrackColor = accent.copy(alpha = 0.35f), disabledCheckedThumbColor = Color.White.copy(alpha = 0.6f),
    )

    // Open all the way: half up, the last rows sat in the gesture bar and the footer was cut off
    ModalBottomSheet(onDismissRequest = dismiss, containerColor = LocalPalette.current.surface2,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Spacer(Modifier.width(72.dp))
                Text(L("ct.layout.title"), style = sys(17f, FontWeight.SemiBold), color = Ink.text, textAlign = TextAlign.Center, modifier = Modifier.weight(1f))
                TextButton(onClick = dismiss, modifier = Modifier.width(72.dp)) {
                    Text(L("mw4.ui.done"), color = accent, fontWeight = FontWeight.SemiBold)
                }
            }
            if (locked) {
                Row(
                    Modifier.fillMaxWidth().clickable { dismiss(); AppState.push(Route.Premium) }.padding(horizontal = 32.dp, vertical = 6.dp),
                    horizontalArrangement = Arrangement.End, verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.Filled.Lock, null, tint = accent, modifier = Modifier.size(12.dp))
                    Spacer(Modifier.width(4.dp))
                    Text(L("mw4.ui.app_icon.premium"), style = sys(12f, FontWeight.SemiBold), color = accent)
                }
            } else Spacer(Modifier.height(8.dp))
            Column(Modifier.padding(horizontal = 16.dp).fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(LocalPalette.current.surface)) {
                rows.forEachIndexed { index, item ->
                    if (index > 0) Box(Modifier.padding(start = 16.dp).fillMaxWidth().height(0.5.dp).background(Ink.muted.copy(alpha = 0.2f)))
                    val canUp = !locked && index > 0
                    val canDown = !locked && index < rows.size - 1
                    Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp, top = 4.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(item.icon, null, tint = accent, modifier = Modifier.size(20.dp))
                        Spacer(Modifier.width(12.dp))
                        Text(item.title, style = sys(16f), color = if (locked) Ink.muted else Ink.text, modifier = Modifier.weight(1f))
                        Switch(
                            checked = locked || item.id !in layout.hidden, enabled = !locked, colors = switchColors,
                            onCheckedChange = { show -> layout.toggled(ids, item.id, show)?.let { hidden = it } },
                        )
                        IconButton(onClick = { order = layout.moved(ids, index, -1) }, enabled = canUp) {
                            Icon(Icons.Filled.KeyboardArrowUp, L("ct.android.move_up"), tint = Ink.muted, modifier = Modifier.alpha(if (canUp) 1f else 0.3f))
                        }
                        IconButton(onClick = { order = layout.moved(ids, index, 1) }, enabled = canDown) {
                            Icon(Icons.Filled.KeyboardArrowDown, L("ct.android.move_down"), tint = Ink.muted, modifier = Modifier.alpha(if (canDown) 1f else 0.3f))
                        }
                    }
                }
            }
            Text(L("ct.layout.footer"), style = sys(12.5f), color = Ink.muted, modifier = Modifier.padding(horizontal = 32.dp, vertical = 6.dp))
            if (layout.order.isNotEmpty() || layout.hidden.isNotEmpty()) {
                TextButton(onClick = { order = ""; hidden = "" }, enabled = !locked, modifier = Modifier.padding(horizontal = 20.dp)) {
                    Text(L("ct.layout.reset"), color = if (locked) Ink.muted else accent)
                }
            }
        }
    }
}
