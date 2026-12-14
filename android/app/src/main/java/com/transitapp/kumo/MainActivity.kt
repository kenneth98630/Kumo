package com.transitapp.kumo

import android.Manifest
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import com.transitapp.kumo.config.AppConstants
import com.transitapp.kumo.ui.RadarViewModel
import com.transitapp.kumo.ui.screens.HomeRadarScreen
import org.osmdroid.config.Configuration

class MainActivity : ComponentActivity() {
    private val viewModel: RadarViewModel by viewModels()

    private val locationPermissionLauncher =
        registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
            viewModel.bootstrapIfNeeded()
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.auto(
                android.graphics.Color.TRANSPARENT,
                android.graphics.Color.TRANSPARENT
            ),
            navigationBarStyle = SystemBarStyle.auto(
                android.graphics.Color.TRANSPARENT,
                android.graphics.Color.TRANSPARENT
            )
        )

        // Configure osmdroid user agent (required by OpenStreetMap tile servers)
        Configuration.getInstance().userAgentValue = AppConstants.USER_AGENT

        setContent {
            HomeRadarScreen(viewModel = viewModel)
        }

        if (!viewModel.engine.locationProvider.hasLocationPermission()) {
            locationPermissionLauncher.launch(
                arrayOf(
                    Manifest.permission.ACCESS_FINE_LOCATION,
                    Manifest.permission.ACCESS_COARSE_LOCATION
                )
            )
        }
    }

    override fun onResume() {
        super.onResume()
        viewModel.bootstrapIfNeeded()
    }
}
