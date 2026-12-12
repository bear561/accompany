package com.accompany.app

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatNotifyDeduperTest {
    @Test
    fun liveNotificationThenSameCatchUpDoesNotAlertTwice() {
        val deduper = ChatNotifyDeduper()
        assertTrue(deduper.shouldNotify(2, "b"))
        assertFalse(deduper.shouldNotify(2, "b"))
    }

    @Test
    fun newLatestMessageAlertsAgain() {
        val deduper = ChatNotifyDeduper()
        assertTrue(deduper.shouldNotify(2, "b"))
        assertTrue(deduper.shouldNotify(3, "c"))
    }

    @Test
    fun rememberSilentlyThenSameSignatureDoesNotAlert() {
        val deduper = ChatNotifyDeduper()
        deduper.remember(2, "b")
        assertFalse(deduper.shouldNotify(2, "b"))
    }

    @Test
    fun resetAllowsTheSameSignatureToAlertAgain() {
        val deduper = ChatNotifyDeduper()
        assertTrue(deduper.shouldNotify(2, "b"))
        deduper.reset()
        assertTrue(deduper.shouldNotify(2, "b"))
    }
}