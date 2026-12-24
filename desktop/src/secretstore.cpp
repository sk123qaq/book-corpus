#include "secretstore.h"

#ifdef BC_HAVE_LIBSECRET
#pragma push_macro("signals")
#pragma push_macro("slots")
#pragma push_macro("emit")
#undef signals
#undef slots
#undef emit
#include <libsecret/secret.h>
#pragma pop_macro("emit")
#pragma pop_macro("slots")
#pragma pop_macro("signals")
#endif

namespace {

#ifdef BC_HAVE_LIBSECRET
const SecretSchema *bookCorpusSchema() {
    static const SecretSchema schema = {
        "io.github.bookcorpus.desktop.secret",
        SECRET_SCHEMA_NONE,
        {
            {"slot", SECRET_SCHEMA_ATTRIBUTE_STRING},
            {nullptr, SECRET_SCHEMA_ATTRIBUTE_STRING},
        },
        0,
        nullptr,
        nullptr,
        nullptr,
        nullptr,
        nullptr,
        nullptr,
        nullptr,
    };
    return &schema;
}
#endif

} // namespace

SecretStore::SecretStore(QObject *parent) : QObject(parent) {}

bool SecretStore::available() const {
#ifdef BC_HAVE_LIBSECRET
    return true;
#else
    return false;
#endif
}

QString SecretStore::loadSecret(const QString &slot) const {
#ifdef BC_HAVE_LIBSECRET
    if (qEnvironmentVariable("QT_QPA_PLATFORM") == QLatin1String("offscreen")
        && qEnvironmentVariableIsEmpty("BOOK_CORPUS_ALLOW_SECRET_IN_TESTS")) {
        return {};
    }
    GError *error = nullptr;
    const QByteArray slotUtf8 = slot.toUtf8();
    gchar *raw = secret_password_lookup_sync(bookCorpusSchema(), nullptr, &error, "slot", slotUtf8.constData(), nullptr);
    if (error) {
        g_error_free(error);
        return {};
    }
    if (!raw)
        return {};
    const QString result = QString::fromUtf8(raw);
    secret_password_free(raw);
    return result;
#else
    Q_UNUSED(slot);
    return {};
#endif
}

bool SecretStore::hasSecret(const QString &slot) const {
    return !loadSecret(slot).isEmpty();
}

bool SecretStore::saveSecret(const QString &slot, const QString &value, QString *errorOut) const {
#ifdef BC_HAVE_LIBSECRET
    GError *error = nullptr;
    const QByteArray slotUtf8 = slot.toUtf8();
    const QByteArray valUtf8 = value.toUtf8();
    const QByteArray label = QStringLiteral("Book Corpus (%1)").arg(slot).toUtf8();
    const gboolean ok = secret_password_store_sync(bookCorpusSchema(), SECRET_COLLECTION_DEFAULT, label.constData(),
                                                   valUtf8.constData(), nullptr, &error, "slot", slotUtf8.constData(),
                                                   nullptr);
    if (!ok) {
        if (errorOut)
            *errorOut = error ? QString::fromUtf8(error->message) : QStringLiteral("写入系统密钥环失败");
        if (error)
            g_error_free(error);
        return false;
    }
    return true;
#else
    Q_UNUSED(slot);
    Q_UNUSED(value);
    if (errorOut)
        *errorOut = QStringLiteral("当前构建未链接 libsecret，无法持久化保存密钥，请使用环境变量传入");
    return false;
#endif
}

bool SecretStore::deleteSecret(const QString &slot, QString *errorOut) const {
#ifdef BC_HAVE_LIBSECRET
    GError *error = nullptr;
    const QByteArray slotUtf8 = slot.toUtf8();
    const gboolean ok =
        secret_password_clear_sync(bookCorpusSchema(), nullptr, &error, "slot", slotUtf8.constData(), nullptr);
    if (error) {
        if (errorOut)
            *errorOut = QString::fromUtf8(error->message);
        g_error_free(error);
        return false;
    }
    return ok || true;
#else
    Q_UNUSED(slot);
    if (errorOut)
        *errorOut = QStringLiteral("当前构建未链接 libsecret");
    return false;
#endif
}
