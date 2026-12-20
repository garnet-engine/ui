require "./locale_scripts"

module Garnet::UI
  # Resolve the script of a language tag independently of message fallback.
  # Ignore extensions and private-use subtags, which can resemble scripts.
  def self.writing_direction(locale : String) : Layout::WritingDirection
    parts = locale.downcase.tr("_", "-").split('-')
    language = parts.first
    return Layout::WritingDirection::LTR if language.size < 2
    subtag = parts[1]?
    if subtag && subtag.matches?(/\A[a-z]{4}\z/) && subtag != "zzzz"
      rtl = LocaleScripts::RTL_SCRIPTS.includes?(subtag)
    else
      region = subtag == "zzzz" ? parts[2]? : subtag
      rtl = LocaleScripts::RTL_LANGUAGES.includes?(language)
      rtl = !rtl if region && LocaleScripts::REVERSED_REGIONS.includes?("#{language}-#{region}")
    end
    rtl ? Layout::WritingDirection::RTL : Layout::WritingDirection::LTR
  end
end
