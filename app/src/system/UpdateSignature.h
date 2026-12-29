/**
 * @file UpdateSignature.h
 * @brief アプリの更新ファイル(.ocapp)の署名の確認。
 *
 * .ocapp の中の manifest.sig が、manifest.json の署名(ECDSA P-256 / SHA-256、DER)。作るのは scripts/make-app-update.sh
 * (鍵はビルドする PC の <作業フォルダ>/app-keys/app-update.key.pem)。manifest.json には payload.tar.gz の sha256 が
 * 入っているので、manifest.json の署名が合えば中身全体を信用できる。
 * 確かめる側の鍵は、動いている版の share/opencruise/app-update.pub.pem(opencruise のレシピが入れる)。
 */
#pragma once

#include <QByteArray>
#include <QString>

namespace opencruise {

enum class SignatureResult {
    Valid,       ///< 署名が合っている
    NoKey,       ///< 確かめる鍵がこの版に入っていない(開発 PC など)。確かめられない
    BadKey,      ///< 鍵のファイルはあるが読めない
    Missing,     ///< 更新ファイルに署名が無い
    Invalid,     ///< 署名が合わない
};

/// manifest(manifest.json の中身そのまま)の署名 signature を、publicKeyPath の鍵(PEM)で確かめる
SignatureResult verifyUpdateSignature(const QByteArray &manifest, const QByteArray &signature, const QString &publicKeyPath);

} // namespace opencruise
