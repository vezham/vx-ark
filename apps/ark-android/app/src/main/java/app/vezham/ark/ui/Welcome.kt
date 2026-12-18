package app.vezham.ark.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.LinearScale
import androidx.compose.material.icons.rounded.Shield
import androidx.compose.material.icons.rounded.Swipe
import androidx.compose.material.icons.rounded.ViewCarousel
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.vezham.ark.design.Feel
import app.vezham.ark.design.Palette
import app.vezham.ark.design.tr
import kotlinx.coroutines.launch

private data class WelcomeStep(
    val icon: ImageVector,
    val title: String,
    val body: String,
)

@Composable
fun WelcomeScreen(
    onDone: () -> Unit,
) {
    val colors = Palette.current
    val steps = listOf(
        WelcomeStep(
            Icons.Rounded.LinearScale,
            tr("Welcome to Ark"),
            tr("Tap the address bar to search or enter a web address. Touch and hold it to open the page menu."),
        ),
        WelcomeStep(
            Icons.Rounded.Swipe,
            tr("Switch tabs"),
            tr("Swipe across the address bar to switch tabs. Swipe up to see all your tabs."),
        ),
        WelcomeStep(
            Icons.Rounded.ViewCarousel,
            tr("Your tabs"),
            tr("Touch and hold a tab to pin it or add a bookmark. In Cards view, swipe left to close a tab."),
        ),
        WelcomeStep(
            Icons.Rounded.Shield,
            tr("Site controls"),
            tr("Ark blocks common ads and trackers. If a page breaks, open the page menu to allow ads on that site."),
        ),
    )

    val pagerState = rememberPagerState(pageCount = { steps.size })
    val scope = rememberCoroutineScope()

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.ground)
            .statusBarsPadding()
            .navigationBarsPadding(),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        HorizontalPager(
            state = pagerState,
            modifier = Modifier.weight(1f).fillMaxWidth(),
        ) { idx ->
            val step = steps[idx]
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center,
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 36.dp, vertical = 16.dp),
            ) {
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier
                        .size(120.dp)
                        .clip(CircleShape)
                        .background(colors.wash),
                ) {
                    Icon(
                        imageVector = step.icon,
                        contentDescription = null,
                        tint = colors.ink,
                        modifier = Modifier.size(46.dp),
                    )
                }
                Spacer(Modifier.height(24.dp))
                Text(
                    text = step.title,
                    textAlign = TextAlign.Center,
                    fontSize = 26.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = colors.ink,
                )
                Spacer(Modifier.height(14.dp))
                Text(
                    text = step.body,
                    fontSize = 16.sp,
                    color = colors.muted,
                    textAlign = TextAlign.Center,
                    lineHeight = 23.sp,
                )
            }
        }

        // Page indicator dots
        Row(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.padding(bottom = 24.dp),
        ) {
            repeat(steps.size) { idx ->
                val active = pagerState.currentPage == idx
                Box(
                    modifier = Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(if (active) colors.ink else colors.faint),
                )
            }
        }

        // Next / Start browsing pill button
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 24.dp)
                .padding(bottom = 24.dp)
                .height(52.dp)
                .clip(CircleShape)
                .background(colors.wash)
                .clickable {
                    Feel.tick()
                    if (pagerState.currentPage < steps.lastIndex) {
                        scope.launch { pagerState.animateScrollToPage(pagerState.currentPage + 1) }
                    } else {
                        onDone()
                    }
                },
        ) {
            Text(
                text = tr(if (pagerState.currentPage < steps.lastIndex) "Next" else "Start browsing"),
                fontSize = 16.sp,
                fontWeight = FontWeight.Medium,
                color = colors.ink,
            )
        }
    }
}
