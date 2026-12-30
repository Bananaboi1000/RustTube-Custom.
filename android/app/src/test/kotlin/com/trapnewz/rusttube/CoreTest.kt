package com.trapnewz.rusttube

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CoreTest {
    private fun video(id: String, length: String? = null) = Item(Kind.VIDEO, id, "Title", length = length)

    @Test
    fun `time is written like on YouTube`() {
        assertEquals("0:07", clock(7.9))
        assertEquals("12:05", clock(725.0))
        assertEquals("1:02:03", clock(3723.0))
        assertEquals("0:00", clock(-3.0))
    }

    @Test
    fun `lengths are read`() {
        assertEquals(3723.0, video("a", "1:02:03").seconds!!, 0.0)
        assertEquals(65.0, video("a", "1:05").seconds!!, 0.0)
        assertNull(video("a", "5.9K videos").seconds)
        assertNull(video("a").seconds)
    }

    @Test
    fun `the next part brings nothing twice`() {
        val first = Feed(listOf(Block(items = listOf(video("a"), video("b")))), more = "1")
        val next = Feed(listOf(Block(items = listOf(video("b"), video("c")))), more = null)
        val both = first.plus(next)
        assertEquals(listOf("a", "b", "c"), both.items.map { it.id })
        assertEquals(1, both.blocks.size)
        assertNull(both.more)
    }

    @Test
    fun `a video and a playlist can have the same id`() {
        val both = Feed(listOf(Block(items = listOf(video("a"))))).plus(Feed(listOf(Block(items = listOf(Item(Kind.PLAYLIST, "a", "List"))))))
        assertEquals(2, both.items.size)
    }

    @Test
    fun `versions are compared by their numbers`() {
        assertTrue(Updates.isNewer("0.1.10", than = "0.1.9"))
        assertTrue(Updates.isNewer("0.2", than = "0.1.9"))
        assertFalse(Updates.isNewer("0.1.0", than = "0.1.0"))
        assertFalse(Updates.isNewer("0.1", than = "0.1.0"))
        assertFalse(Updates.isNewer("0.0.9", than = "0.1.0"))
    }

    @Test
    fun `replies of the core are read`() {
        val feed = json.decodeFromString<Feed>("""{"blocks":[{"title":null,"layout":"shelf","items":[{"kind":"short","id":"x","title":"T","new":1}]}],"more":"m"}""")
        assertEquals(Layout.SHELF, feed.blocks[0].layout)
        assertEquals(Kind.SHORT, feed.items[0].kind)
    }
}
