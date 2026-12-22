local ok, i18n = pcall(require, "skoob_i18n")
local _ = (ok and i18n and i18n._) or require("gettext")

return {
    version = "2.1.2",
    fullname = _("Skoob"),
    description = _([[Sync your reading progress, bookshelf, ratings, and annual reading goal with Skoob, with offline queue support.]]),
}
