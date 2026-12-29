/**
 * @file UpdateSignature.cpp
 * @brief アプリの更新ファイルの署名の確認(OpenSSL)。
 */
#include "UpdateSignature.h"

#include <QFile>

#include <memory>

#include <openssl/bio.h>
#include <openssl/err.h>
#include <openssl/evp.h>
#include <openssl/pem.h>

namespace opencruise {

SignatureResult verifyUpdateSignature(const QByteArray &manifest, const QByteArray &signature, const QString &publicKeyPath) {
    QFile f(publicKeyPath);
    if (!f.exists()) return SignatureResult::NoKey;
    if (!f.open(QIODevice::ReadOnly)) return SignatureResult::BadKey;
    const QByteArray pem = f.read(16384);

    const std::unique_ptr<BIO, decltype(&BIO_free)> bio(BIO_new_mem_buf(pem.constData(), int(pem.size())), &BIO_free);
    const std::unique_ptr<EVP_PKEY, decltype(&EVP_PKEY_free)> key(
        bio ? PEM_read_bio_PUBKEY(bio.get(), nullptr, nullptr, nullptr) : nullptr, &EVP_PKEY_free);
    if (!key) { ERR_clear_error(); return SignatureResult::BadKey; }
    if (signature.isEmpty()) return SignatureResult::Missing;

    const std::unique_ptr<EVP_MD_CTX, decltype(&EVP_MD_CTX_free)> ctx(EVP_MD_CTX_new(), &EVP_MD_CTX_free);
    const bool ok = ctx && EVP_DigestVerifyInit(ctx.get(), nullptr, EVP_sha256(), nullptr, key.get()) == 1
                    && EVP_DigestVerify(ctx.get(), reinterpret_cast<const unsigned char *>(signature.constData()), size_t(signature.size()),
                                        reinterpret_cast<const unsigned char *>(manifest.constData()), size_t(manifest.size())) == 1;
    // OpenSSL のエラーの列はスレッドで 1 つ。残すと、同じスレッドの他の処理(TLS)が自分のエラーと取り違える
    ERR_clear_error();
    return ok ? SignatureResult::Valid : SignatureResult::Invalid;
}

} // namespace opencruise
