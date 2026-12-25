#!/usr/bin/env bash
# 重新產生測試用的假憑證。平常不用跑，檔案已經在這個資料夾裡，有效期 20 年。
# 用法：cd worker/test-fixtures && bash make-fixtures.sh
# 產出三條鏈：
#   a-*：root P-384、intermediate P-384、leaf P-256，簽章用 SHA-384，帶 Apple 的兩個標記
#   b-*：三張都是 P-256，簽章用 SHA-256，帶標記（測另一種簽章演算法，也拿來當「別人的 root」）
#   c-*：跟 b 一樣但不帶標記（測沒有標記會被擋）
# 只留 leaf 的私鑰（測試要拿它簽假的購買憑證），root 和 intermediate 的私鑰用完就刪。
set -euo pipefail
export MSYS_NO_PATHCONV=1
NOTE="測試用的假憑證／假金鑰，只給 worker.test.mjs 用。跟 Apple 沒有關係，不能拿來驗真的購買。"

make_chain() {
  local name=$1 ca_curve=$2 hash=$3 ext=$4
  openssl ecparam -name "$ca_curve" -genkey -noout -out root-key.tmp
  openssl req -x509 -new -key root-key.tmp "-$hash" -days 7300 -config openssl.cnf -extensions v3_root \
    -subj "/CN=Guaxiang Test Root $name (NOT APPLE)" -out root.tmp
  openssl ecparam -name "$ca_curve" -genkey -noout -out int-key.tmp
  openssl req -new -key int-key.tmp -config openssl.cnf -subj "/CN=Guaxiang Test Intermediate $name" -out int.csr.tmp
  openssl x509 -req -in int.csr.tmp -CA root.tmp -CAkey root-key.tmp -set_serial 2 "-$hash" -days 7300 \
    -extfile openssl.cnf -extensions "${ext}_int" -out int.tmp
  openssl ecparam -name prime256v1 -genkey -noout -out leaf-key.tmp
  openssl req -new -key leaf-key.tmp -config openssl.cnf -subj "/CN=Guaxiang Test Leaf $name" -out leaf.csr.tmp
  openssl x509 -req -in leaf.csr.tmp -CA int.tmp -CAkey int-key.tmp -set_serial 3 "-$hash" -days 7300 \
    -extfile openssl.cnf -extensions "${ext}_leaf" -out leaf.tmp
  openssl pkcs8 -topk8 -nocrypt -in leaf-key.tmp -out leaf-key8.tmp
  for part in root int leaf; do
    { echo "$NOTE"; openssl x509 -in "$part.tmp"; } > "$name-$part.pem"
  done
  { echo "$NOTE"; cat leaf-key8.tmp; } > "$name-leaf-key.pem"
  rm -f ./*.tmp
}

make_chain a secp384r1 sha384 v3
make_chain b prime256v1 sha256 v3
make_chain c prime256v1 sha256 plain
echo "好了"
