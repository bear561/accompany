package com.accompany.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PresenceNotificationSpecTest {
    @Test
    fun onlineEventsAlertEveryTimeAndUseTheirOwnId() {
        val online = presenceNotificationSpec(true)
        val offline = presenceNotificationSpec(false)

        assertFalse(online.alertOnce)
        assertFalse(online.silent)
        assertNotEquals(online.id, offline.id)
        assertTrue(offline.alertOnce)
        assertTrue(offline.silent)
        assertEquals("presence_online_v2", online.channel)
        assertEquals("presence_offline_v2", offline.channel)
    }
}