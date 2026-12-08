package com.wahab.virtualmousemobile

import android.content.Context
import android.view.LayoutInflater
import android.view.View
import android.widget.Button
import android.widget.ImageView
import android.widget.RatingBar
import android.widget.TextView
import com.google.android.gms.ads.nativead.NativeAd
import com.google.android.gms.ads.nativead.NativeAdView
import io.flutter.plugins.googlemobileads.GoogleMobileAdsPlugin

class NativeAdFactory(private val context: Context) : GoogleMobileAdsPlugin.NativeAdFactory {
    override fun createNativeAd(nativeAd: NativeAd, customOptions: Map<String, Any>?): NativeAdView {
        val adView = LayoutInflater.from(context).inflate(R.layout.native_ad_layout, null) as NativeAdView

        val headline = adView.findViewById<TextView>(R.id.ad_headline)
        val body = adView.findViewById<TextView>(R.id.ad_body)
        val icon = adView.findViewById<ImageView>(R.id.ad_icon)
        val cta = adView.findViewById<Button>(R.id.ad_cta)
        val stars = adView.findViewById<RatingBar>(R.id.ad_stars)
        val advertiser = adView.findViewById<TextView>(R.id.ad_advertiser)

        headline.text = nativeAd.headline
        adView.headlineView = headline

        adView.bodyView = body
        val bodyText = nativeAd.body
        if (bodyText.isNullOrEmpty()) {
            body.visibility = View.GONE
        } else {
            body.text = bodyText
            body.visibility = View.VISIBLE
        }

        adView.iconView = icon
        val iconDrawable = nativeAd.icon?.drawable
        if (iconDrawable == null) {
            icon.visibility = View.GONE
        } else {
            icon.setImageDrawable(iconDrawable)
            icon.visibility = View.VISIBLE
        }

        adView.callToActionView = cta
        val ctaText = nativeAd.callToAction
        if (ctaText.isNullOrEmpty()) {
            cta.visibility = View.GONE
        } else {
            cta.text = ctaText
            cta.visibility = View.VISIBLE
        }

        adView.starRatingView = stars
        val rating = nativeAd.starRating
        if (rating == null) {
            stars.visibility = View.GONE
        } else {
            stars.rating = rating.toFloat()
            stars.visibility = View.VISIBLE
        }

        adView.advertiserView = advertiser
        val advertiserText = nativeAd.advertiser
        if (advertiserText.isNullOrEmpty()) {
            advertiser.visibility = View.GONE
        } else {
            advertiser.text = advertiserText
            advertiser.visibility = View.VISIBLE
        }

        adView.setNativeAd(nativeAd)
        return adView
    }
}
