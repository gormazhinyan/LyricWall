package app.lyricwall

object CoverLink {
    private val spotify = Regex("""^(https://(?:i\.scdn\.co|image-cdn[a-z0-9-]*\.spotifycdn\.com)/image/ab67616d)0000(?:1e02|4851)([0-9a-f]+)$""")
    private val google = Regex("""^(https://[a-z0-9]+\.googleusercontent\.com/[^=]+=)w\d+-h\d+(.*)$""")
    private val yandex = Regex("""^(https://avatars\.yandex\.net/.+/)\d{2,3}x\d{2,3}$""")

    fun larger(link: String): String {
        spotify.find(link)?.let { return it.groupValues[1] + "0000b273" + it.groupValues[2] }
        google.find(link)?.let { return it.groupValues[1] + "w720-h720" + it.groupValues[2] }
        yandex.find(link)?.let { return it.groupValues[1] + "600x600" }
        return link
    }
}
