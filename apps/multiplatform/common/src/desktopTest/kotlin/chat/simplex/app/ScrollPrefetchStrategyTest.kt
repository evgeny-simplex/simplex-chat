package chat.simplex.app

import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.lazy.layout.LazyLayoutPrefetchState
import chat.simplex.common.views.chat.chatItemsListState
import kotlin.test.Test
import kotlin.test.assertEquals

private const val ROW_HEIGHT = 50

class ScrollPrefetchStrategyTest {
  @Test
  fun newItemSchedulesNoPrefetchUntilTheNextScroll() {
    assertEquals(listOf("scroll", "prefetch 10", "new item", "prefetch 11", "scroll"), prefetches(LazyListPrefetchStrategy()))
    assertEquals(listOf("scroll", "prefetch 10", "new item", "scroll", "prefetch 11"), prefetches(chatItemsListState(0, 0).prefetchStrategy()))
  }

  private fun LazyListState.prefetchStrategy(): LazyListPrefetchStrategy =
    LazyListState::class.java.getDeclaredField("prefetchStrategy").also { it.isAccessible = true }.get(this) as LazyListPrefetchStrategy

  private fun prefetches(strategy: LazyListPrefetchStrategy): List<String> {
    val log = mutableListOf<String>()
    val scope = object : LazyListPrefetchScope {
      override fun schedulePrefetch(index: Int, onPrefetchFinished: (LazyListPrefetchResultScope.() -> Unit)?): LazyLayoutPrefetchState.PrefetchHandle {
        log += "prefetch $index"
        return LazyLayoutPrefetchState().schedulePrecomposition(index)
      }
    }
    with(strategy) {
      scope.onVisibleItemsUpdated(layout(0..9, 100))
      log += "scroll"
      scope.onScroll(-10f, layout(0..9, 100))
      log += "new item"
      scope.onVisibleItemsUpdated(layout(1..10, 101))
      log += "scroll"
      scope.onScroll(-10f, layout(1..10, 101))
    }
    return log
  }

  private fun layout(visible: IntRange, count: Int) = object : LazyListLayoutInfo {
    override val visibleItemsInfo: List<LazyListItemInfo> = visible.map { i ->
      object : LazyListItemInfo {
        override val index = i
        override val key: Any = i
        override val offset = (i - visible.first) * ROW_HEIGHT
        override val size = ROW_HEIGHT
      }
    }
    override val viewportStartOffset = 0
    override val viewportEndOffset = visible.count() * ROW_HEIGHT
    override val totalItemsCount = count
  }
}
