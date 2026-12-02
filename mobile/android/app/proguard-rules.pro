# Commons Compress creates ZIP extra-field implementations reflectively.
-keep class org.apache.commons.compress.archivers.zip.** implements org.apache.commons.compress.archivers.zip.ZipExtraField {
    public <init>();
}

# yt-dlp metadata is deserialized into these models with Jackson reflection.
-keep class com.yausername.youtubedl_android.mapper.** { *; }
