package com.transitapp.kumo.config

object AppConstants {
    const val HK_BUS_INDEX_URL = "https://data.hkbus.app/routeFareList.min.json"
    const val HK_BUS_INDEX_FALLBACK_URL =
        "https://raw.githubusercontent.com/hkbus/hk-bus-crawling/gh-pages/routeFareList.min.json"

    const val KMB_ETA_BASE_URL = "https://data.etabus.gov.hk/v1/transport/kmb/eta"
    const val KMB_STOP_ETA_BASE_URL = "https://data.etabus.gov.hk/v1/transport/kmb/stop-eta"
    const val CTB_ETA_BASE_URL = "https://rt.data.gov.hk/v2/transport/citybus/eta/CTB"

    const val DEFAULT_WALK_RADIUS_METERS = 500.0
    const val MIN_WALK_RADIUS_METERS = 300.0
    const val MAX_WALK_RADIUS_METERS = 800.0
    const val WALKING_SPEED_METERS_PER_MIN = 75.0
    const val DETOUR_MULTIPLIER = 1.3
    const val USER_AGENT = "Kumo-Android/0.6.1 (https://github.com/kenneth98630/Kumo)"
}
