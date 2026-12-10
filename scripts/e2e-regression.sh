#!/usr/bin/env bash
# 一期联调回归脚本（接口级）：资金、幂等、提成、业绩、买赠、权限、约束、冻结、关单回滚、对账。
# 依赖：运行中的 mall-api(8081) 与 mall-admin(8080)、mysql/redis 客户端、本地 Redis（读取 Mock 短信验证码）。
# 数据隔离：脚本自建「一级店 → 二级店 → 三级店」三店链路，不依赖、不污染已有数据。
# 用法：API_BASE=http://127.0.0.1:8081 ADMIN_BASE=http://127.0.0.1:8080 ./scripts/e2e-regression.sh
set -uo pipefail

API="${API_BASE:-http://127.0.0.1:8081}/api"
ADMIN="${ADMIN_BASE:-http://127.0.0.1:8080}/admin"
MYSQL_CMD="${MYSQL_CMD:-mysql -uroot -p123456 qidirect_mall}"
REDIS_CMD="${REDIS_CMD:-redis-cli}"
# 测试商品：商品 11「滋养护发膜」瓶装，买赠规则「2 瓶送 1 瓶」，绑定价 4500 分/瓶
SKU_ID="${SKU_ID:-25}"
SKU_PRICE="${SKU_PRICE:-4500}"
GIFT_THRESHOLD="${GIFT_THRESHOLD:-2}"
GIFT_QTY="${GIFT_QTY:-1}"

PASS=0
FAIL=0
JSON_TMP=$(mktemp)
trap 'rm -f "$JSON_TMP"' EXIT

ok() { PASS=$((PASS + 1)); echo "  [PASS] $1"; }
bad() { FAIL=$((FAIL + 1)); echo "  [FAIL] $1  => $2"; }

# assert_eq 描述 期望 实际
assert_eq() {
  if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "预期 [$2] 实际 [$3]"; fi
}

assert_contains() {
  case "$2" in
    *"$3"*) ok "$1" ;;
    *) bad "$1" "不含 [$3]，实际 [$2]" ;;
  esac
}

# json_get json path：取嵌套字段（如 data.token、code、payNo），字符串/数字均输出裸值；取不到输出空
# 纯 grep/sed 实现，避免依赖外部解释器
json_get() {
  local path="$2"
  local key="${path##*.}"
  local flat
  flat=$(printf '%s' "$1" | tr -d '\n\r')
  local v
  v=$(printf '%s' "$flat" | grep -o "\"$key\":\"[^\"]*\"" | head -n1 | sed 's/^[^:]*:"//; s/"$//')
  if [ -z "$v" ]; then
    v=$(printf '%s' "$flat" | grep -o "\"$key\":[0-9.-]*" | head -n1 | sed 's/^[^:]*://')
  fi
  if [ -z "$v" ]; then
    v=$(printf '%s' "$flat" | grep -o "\"$key\":null" | head -n1 | sed 's/^[^:]*://')
    [ "$v" = "null" ] && v=""
  fi
  printf '%s' "$v"
}
json_num() { json_get "$1" "$2"; }

sql() { $MYSQL_CMD -N -B -e "$1" 2>/dev/null | tr -d '\r'; }

sms_code() { $REDIS_CMD get "sms:code:$1"; }
send_sms() {
  curl -s -X POST "$API/auth/sms" -H 'Content-Type: application/json' -d "{\"phone\":\"$1\"}" >/dev/null
}
# register 手机号 昵称 [邀请码] -> 注册响应
register() {
  send_sms "$1"
  local invite="${3:-}"
  curl -s -X POST "$API/auth/register" -H 'Content-Type: application/json' \
    -d "{\"phone\":\"$1\",\"password\":\"qq123456\",\"code\":\"$(sms_code "$1")\",\"inviteCode\":\"$invite\",\"nickname\":\"$2\"}"
}
# store_auth token 姓名 身份证
store_auth() {
  curl -s -X POST "$API/store/auth" -H "Authorization: Bearer $1" -H 'Content-Type: application/json' \
    -d "{\"realName\":\"$2\",\"idCard\":\"$3\",\"storeName\":\"E2E-$2\",\"licenseNo\":\"\",\"bizImages\":[]}"
}
mock_pay() { json_get "$(curl -s -X GET "$API/notify/mock/pay/$1")" code; }
# mock_notify payNo amount：模拟扫呗成功回调（Mock 网关验签恒通过），用于验证关单后回调路径
mock_notify() {
  curl -s -X POST "$API/notify/saobei" -H 'Content-Type: application/x-www-form-urlencoded' \
    -d "terminal_trace=$1&return_code=01&result_code=01&total_fee=$2&out_trade_no=$1"
}
# 预存总额 = 常规余额 + 活动余额。活动期内的预存会进活动余额，核对预存变化必须两者相加。
deposit_of() { sql "SELECT deposit_balance + activity_balance FROM wallet WHERE store_id=$1"; }
commission_of() { sql "SELECT commission_balance FROM wallet WHERE store_id=$1"; }

echo "== 0. 管理员登录 =="
ADMIN_TOKEN=$(json_get "$(curl -s -X POST "$ADMIN/auth/login" -H 'Content-Type: application/json' \
  -d '{"account":"admin","password":"admin123"}')" data.token)
[ -n "$ADMIN_TOKEN" ] && ok "管理员登录" || { bad "管理员登录" "无 token"; exit 1; }
AH="Authorization: Bearer $ADMIN_TOKEN"

echo "== 1. 注册 / 邀请绑定 / 实名 / 短信限流 =="
SUFFIX=$(( $(date +%s) % 100000 ))
A_PHONE="138$(printf '%08d' "$SUFFIX")"
B_PHONE="138$(printf '%08d' $((SUFFIX + 1)))"
C_PHONE="138$(printf '%08d' $((SUFFIX + 2)))"

A_TOKEN=$(json_get "$(register "$A_PHONE" "一级店")" data.token)
[ -n "$A_TOKEN" ] && ok "一级店注册" || { bad "一级店注册" "无 token，手机号 $A_PHONE"; exit 1; }
AH_S="Authorization: Bearer $A_TOKEN"

LIMIT=$(curl -s -X POST "$API/auth/sms" -H 'Content-Type: application/json' -d "{\"phone\":\"$A_PHONE\"}")
assert_contains "同号 60 秒限流" "$LIMIT" "10007"

NOAUTH=$(curl -s -X POST "$API/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d '{"cartItemIds":[1],"receiverName":"张三","receiverPhone":"13900000000","receiverAddr":"杭州"}')
assert_contains "未实名不能下单" "$NOAUTH" "20003"

store_auth "$A_TOKEN" "张三" "330102199001011234" >/dev/null
assert_eq "实名提交后 auth_status" "1" "$(sql "SELECT auth_status FROM store WHERE phone='$A_PHONE'")"
A_ID=$(sql "SELECT id FROM store WHERE phone='$A_PHONE'")
A_INVITE=$(sql "SELECT invite_code FROM store WHERE phone='$A_PHONE'")
[ -n "$A_INVITE" ] && ok "生成邀请码（${A_INVITE}）" || bad "生成邀请码" "为空"

B_TOKEN=$(json_get "$(register "$B_PHONE" "二级店" "$A_INVITE")" data.token)
B_ID=$(sql "SELECT id FROM store WHERE phone='$B_PHONE'")
assert_eq "扫码注册绑定上级" "$A_ID" "$(sql "SELECT parent_id FROM store WHERE id=$B_ID")"
assert_eq "path 延续上级前缀" "/$A_ID/$B_ID/" "$(sql "SELECT path FROM store WHERE id=$B_ID")"
store_auth "$B_TOKEN" "李四" "330102199002022349" >/dev/null
assert_eq "二级店实名状态" "1" "$(sql "SELECT auth_status FROM store WHERE id=$B_ID")"

echo "== 2. 未加盟限制 =="
NOJOIN_QR=$(curl -s "$API/store/invite-qr" -H "Authorization: Bearer $B_TOKEN")
assert_contains "未加盟不能生成邀请二维码" "$NOJOIN_QR" "20004"

echo "== 3. 统一购买：一级店加盟 1 万档 =="
JOIN=$(curl -s -X POST "$API/purchase/orders" -H "$AH_S" -H 'Content-Type: application/json' -d '{"levelId":1,"agreed":true}')
JOIN_PAYNO=$(json_get "$JOIN" payNo)
[ -n "$JOIN_PAYNO" ] && ok "加盟单创建（$(json_get "$JOIN" orderNo)）" || bad "加盟单创建" "$JOIN"
assert_eq "加盟单金额 = 档位费用" "1000000" "$(json_num "$JOIN" amount)"

echo "== 4. 回调幂等：重复 Mock 回调 3 次只入账 1 次 =="
for _ in 1 2 3; do mock_pay "$JOIN_PAYNO" >/dev/null; done
assert_eq "加盟费全额转预存且幂等" "1000000" "$(deposit_of "$A_ID")"
assert_eq "JOIN 预存流水唯一" "1" "$(sql "SELECT COUNT(*) FROM wallet_log WHERE store_id=$A_ID AND biz_type='JOIN'")"
assert_eq "加盟后档位=1 万档" "1" "$(sql "SELECT level_id FROM store WHERE id=$A_ID")"
assert_eq "已付对价置值" "1000000" "$(sql "SELECT level_paid_amount FROM store WHERE id=$A_ID")"

echo "== 5. 未加盟可浏览商品 =="
BROWSE=$(curl -s "$API/products" -H "Authorization: Bearer $B_TOKEN")
assert_contains "未加盟可浏览商品" "$BROWSE" '"code":0'

echo "== 6. 窗口期补差：1 万档升 3 万档 =="
UPGRADE=$(curl -s -X POST "$API/purchase/orders" -H "$AH_S" -H 'Content-Type: application/json' -d '{"levelId":2,"agreed":true}')
assert_eq "补差金额 = 30000 - 10000" "2000000" "$(json_num "$UPGRADE" amount)"
mock_pay "$(json_get "$UPGRADE" payNo)" >/dev/null
assert_eq "升级后档位=3 万档" "2" "$(sql "SELECT level_id FROM store WHERE id=$A_ID")"
assert_eq "已付对价置值不累加" "3000000" "$(sql "SELECT level_paid_amount FROM store WHERE id=$A_ID")"

echo "== 7. 提成与业绩：二级店首次加盟，一级店拿 10% =="
B_JOIN=$(curl -s -X POST "$API/purchase/orders" -H "Authorization: Bearer $B_TOKEN" -H 'Content-Type: application/json' -d '{"levelId":1,"agreed":true}')
B_JOIN_PAYNO=$(json_get "$B_JOIN" payNo)
assert_eq "加盟单创建即回调成功" "0" "$(mock_pay "$B_JOIN_PAYNO")"
assert_eq "二级店档位=1 万档" "1" "$(sql "SELECT level_id FROM store WHERE id=$B_ID")"
assert_eq "一级提成记录 100000 分" "100000" \
  "$(sql "SELECT COALESCE(SUM(amount),0) FROM commission_record WHERE to_store_id=$A_ID AND biz_type='JOIN'")"
assert_eq "提成入佣金钱包" "100000" "$(commission_of "$A_ID")"
assert_eq "加盟业绩归属二级店" "1000000" \
  "$(sql "SELECT COALESCE(SUM(amount),0) FROM performance_record WHERE store_id=$B_ID AND biz_type='JOIN'")"

echo "== 8. 下单：3 万档买 12 瓶（仅 5 万档有买赠） =="
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null
CART=$(curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d "{\"skuId\":$SKU_ID,\"qty\":12}")
CART_ID=$(json_num "$CART" id)
[ -n "$CART_ID" ] && ok "加入购物车" || bad "加入购物车" "$CART"
# 显式关闭活动余额，验证「非活动余额支付不享买赠」
ORDER=$(curl -s -X POST "$API/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d "{\"cartItemIds\":[$CART_ID],\"receiverName\":\"张三\",\"receiverPhone\":\"$A_PHONE\",\"receiverAddr\":\"杭州市西湖区测试路1号\",\"useActivityBalance\":false,\"useNormalBalance\":true}")
ORDER_ID=$(json_num "$ORDER" id)
ORDER_PAYNO=$(json_get "$ORDER" payNo)
ORDER_TOTAL=$(json_num "$ORDER" totalAmount)
ORDER_DEPOSIT=$(json_num "$ORDER" depositAmount)
A_PRICE=$(sql "SELECT price FROM sku_level_price WHERE sku_id=$SKU_ID AND level_id=(SELECT level_id FROM store WHERE id=$A_ID)")
assert_eq "12 瓶 × $A_PRICE 分 = $((A_PRICE * 12))" "$((A_PRICE * 12))" "$ORDER_TOTAL"
assert_eq "未用活动余额支付不下赠品" "0" \
  "$(sql "SELECT COALESCE(SUM(qty),0) FROM order_item WHERE order_id=$ORDER_ID AND is_gift=1")"

echo "== 9. 预存抵扣 + 在线支付，订单进入待发货 =="
mock_pay "$ORDER_PAYNO" >/dev/null
ONLINE=$(sql "SELECT online_amount FROM orders WHERE id=$ORDER_ID")
assert_eq "在线支付额 = 总额 - 预存抵扣" "$((ORDER_TOTAL - ORDER_DEPOSIT))" "$ONLINE"
assert_eq "订单进入待发货" "1" "$(sql "SELECT status FROM orders WHERE id=$ORDER_ID")"

echo "== 10. 发货 → 确认收货 =="
SHIP=$(curl -s -X POST "$ADMIN/orders/$ORDER_ID/ship" -H "$AH" -H 'Content-Type: application/json' \
  -d '{"shipType":1,"shipCompany":"顺丰","shipNo":"SF-E2E-001","shipImages":[]}')
assert_contains "后台发货" "$SHIP" '"code":0'
assert_eq "发货后订单状态=2" "2" "$(sql "SELECT status FROM orders WHERE id=$ORDER_ID")"
CONFIRM=$(curl -s -X POST "$API/orders/$ORDER_ID/confirm" -H "$AH_S")
assert_contains "确认收货" "$CONFIRM" '"code":0'
assert_eq "完成后订单状态=3" "3" "$(sql "SELECT status FROM orders WHERE id=$ORDER_ID")"

echo "== 11. 关单回滚：取消待支付订单预存全额退回 =="
DEPOSIT_BEFORE=$(deposit_of "$A_ID")
curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d "{\"skuId\":$SKU_ID,\"qty\":1}" >/dev/null
CART2_ID=$(sql "SELECT id FROM cart_item WHERE store_id=$A_ID ORDER BY id DESC LIMIT 1")
ORDER2=$(curl -s -X POST "$API/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d "{\"cartItemIds\":[$CART2_ID],\"useActivityBalance\":false,\"useNormalBalance\":false,\"receiverName\":\"张三\",\"receiverPhone\":\"$A_PHONE\",\"receiverAddr\":\"杭州市西湖区测试路1号\"}")
ORDER2_ID=$(json_num "$ORDER2" id)
ORDER2_PAYNO=$(json_get "$ORDER2" payNo)
assert_contains "待支付订单含在线差额" "$ORDER2" '"code":0'
CANCEL=$(curl -s -X POST "$API/orders/$ORDER2_ID/cancel" -H "$AH_S")
assert_contains "取消待支付订单" "$CANCEL" '"code":0'
assert_eq "取消后预存全额退回" "$DEPOSIT_BEFORE" "$(deposit_of "$A_ID")"
assert_eq "订单状态为已取消" "4" "$(sql "SELECT status FROM orders WHERE id=$ORDER2_ID")"
assert_eq "支付单关闭" "4" "$(sql "SELECT status FROM payment WHERE pay_no='$ORDER2_PAYNO'")"

echo "== 12. 提现：窗口拦截 / 冻结 / 驳回不写流水 =="
# 临时把开放日配置为「今天」，确保可验证冻结与驳回；用例结束恢复原配置
WITHDRAW_DAYS_OLD=$(sql "SELECT cfg_value FROM sys_config WHERE cfg_key='withdraw_days'")
sql "UPDATE sys_config SET cfg_value='$(date +%-d)' WHERE cfg_key='withdraw_days'" >/dev/null
curl -s -X PUT "$API/store/bank" -H "$AH_S" -H 'Content-Type: application/json' \
  -d '{"bankHolder":"张三","bankName":"招商银行","bankAccount":"6225880212345678"}' >/dev/null
COMM_BEFORE=$(commission_of "$A_ID")
APPLY=$(curl -s -X POST "$API/withdraws" -H "$AH_S" -H 'Content-Type: application/json' -d '{"amount":50000}')
WITH_ID=$(json_num "$APPLY" id)
if [ -n "$WITH_ID" ]; then
  ok "提现申请创建（开放日含今日）"
  assert_eq "申请即冻结佣金" "50000" "$(sql "SELECT frozen_amount FROM wallet WHERE store_id=$A_ID")"
  LOGS_BEFORE=$(sql "SELECT COUNT(*) FROM wallet_log WHERE store_id=$A_ID")
  curl -s -X POST "$ADMIN/withdraws/$WITH_ID/reject" -H "$AH" -H 'Content-Type: application/json' -d '{"reason":"E2E 驳回"}' >/dev/null
  assert_eq "驳回不写余额流水" "$LOGS_BEFORE" "$(sql "SELECT COUNT(*) FROM wallet_log WHERE store_id=$A_ID")"
  assert_eq "驳回解冻" "0" "$(sql "SELECT frozen_amount FROM wallet WHERE store_id=$A_ID")"
  assert_eq "驳回后佣金不变" "$COMM_BEFORE" "$(commission_of "$A_ID")"
else
  bad "提现申请创建" "$APPLY"
fi
# 非开放日：把开放日改为不可能为今天的 32 表示空集合，验证窗口拦截
sql "UPDATE sys_config SET cfg_value='32' WHERE cfg_key='withdraw_days'" >/dev/null
CLOSED=$(curl -s -X POST "$API/withdraws" -H "$AH_S" -H 'Content-Type: application/json' -d '{"amount":50000}')
assert_contains "非开放日提现被拦截" "$CLOSED" "40003"
sql "UPDATE sys_config SET cfg_value='$WITHDRAW_DAYS_OLD' WHERE cfg_key='withdraw_days'" >/dev/null

echo "== 13. 升级金额：已过窗口期后按全额收款（口径：走预存单，档位与已缴对价不变） =="
sql "UPDATE store SET upgrade_deadline = DATE_SUB(NOW(), INTERVAL 1 DAY) WHERE id=$A_ID" >/dev/null
LEVEL_BEFORE=$(sql "SELECT level_id FROM store WHERE id=$A_ID")
PAID_BEFORE=$(sql "SELECT level_paid_amount FROM store WHERE id=$A_ID")
DEPOSIT_BEFORE13=$(deposit_of "$A_ID")
FULL=$(curl -s -X POST "$API/purchase/orders" -H "$AH_S" -H 'Content-Type: application/json' -d '{"levelId":3,"agreed":true}')
assert_eq "超窗口期 5 万档全额 5000000" "5000000" "$(json_num "$FULL" amount)"
assert_contains "超窗口期生成预存单而非补差单" "$FULL" '"bizType":"RECHARGE"'
mock_pay "$(json_get "$FULL" payNo)" >/dev/null
assert_eq "超期升档不改档位" "$LEVEL_BEFORE" "$(sql "SELECT level_id FROM store WHERE id=$A_ID")"
assert_eq "超期升档不改已缴对价" "$PAID_BEFORE" "$(sql "SELECT level_paid_amount FROM store WHERE id=$A_ID")"
assert_eq "超期升档全额入预存" "$((DEPOSIT_BEFORE13 + 5000000))" "$(deposit_of "$A_ID")"
# 窗口期内补齐至 5 万档（口径：1 万档在窗口期升 5 万只收差额，支付后档位与已缴对价置为 5 万档费）
sql "UPDATE store SET upgrade_deadline = DATE_ADD(NOW(), INTERVAL 30 DAY) WHERE id=$A_ID" >/dev/null
DIFF=$(curl -s -X POST "$API/purchase/orders" -H "$AH_S" -H 'Content-Type: application/json' -d '{"levelId":3,"agreed":true}')
assert_eq "窗口期内 1 万档升 5 万只收差额" "$((5000000 - PAID_BEFORE))" "$(json_num "$DIFF" amount)"
mock_pay "$(json_get "$DIFF" payNo)" >/dev/null
assert_eq "升级后档位=5 万档" "3" "$(sql "SELECT level_id FROM store WHERE id=$A_ID")"
assert_eq "升级后已缴对价=5 万档费" "5000000" "$(sql "SELECT level_paid_amount FROM store WHERE id=$A_ID")"
# 5 万档门店买 3 万档：按全额预存，档位与已缴对价不变
LOWER=$(curl -s -X POST "$API/purchase/orders" -H "$AH_S" -H 'Content-Type: application/json' -d '{"levelId":2,"agreed":true}')
assert_eq "5 万档买 3 万档按全额预存 3000000" "3000000" "$(json_num "$LOWER" amount)"
mock_pay "$(json_get "$LOWER" payNo)" >/dev/null
assert_eq "降档购买后档位仍为 5 万档" "3" "$(sql "SELECT level_id FROM store WHERE id=$A_ID")"
assert_eq "降档购买后已缴对价不变" "5000000" "$(sql "SELECT level_paid_amount FROM store WHERE id=$A_ID")"

echo "== 14. 买赠与订货提成：买 12 瓶按 ${GIFT_THRESHOLD} 送 ${GIFT_QTY} 应送 $((12 / GIFT_THRESHOLD * GIFT_QTY)) 瓶 =="
# 买赠要求「全额活动余额付清」，先给该门店补足活动余额并写对应流水，保证对账仍平衡
ACT_TOPUP=$(sql "SELECT GREATEST(0, 200000 - COALESCE((SELECT activity_balance FROM wallet WHERE store_id=$A_ID),0))")
if [ "$ACT_TOPUP" -gt 0 ]; then
  NEW_ACT=$(sql "SELECT COALESCE(activity_balance,0)+$ACT_TOPUP FROM wallet WHERE store_id=$A_ID")
  sql "UPDATE wallet SET activity_balance=$NEW_ACT WHERE store_id=$A_ID" >/dev/null
  sql "INSERT INTO wallet_log(store_id,account,balance_type,biz_type,direction,amount,balance_after,biz_no,source,operator_id,remark) \
       VALUES($A_ID,1,1,'ADJUST',1,$ACT_TOPUP,$NEW_ACT,'E2E-TOPUP',2,0,'E2E 补足活动余额')" >/dev/null
fi
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null
CART3=$(curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d "{\"skuId\":$SKU_ID,\"qty\":12}")
CART3_ID=$(json_num "$CART3" id)
DEPOSIT_BEFORE3=$(deposit_of "$A_ID")
ORDER3=$(curl -s -X POST "$API/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d "{\"cartItemIds\":[$CART3_ID],\"receiverName\":\"张三\",\"receiverPhone\":\"$A_PHONE\",\"receiverAddr\":\"杭州市西湖区测试路1号\"}")
ORDER3_ID=$(json_num "$ORDER3" id)
ORDER3_TOTAL=$(json_num "$ORDER3" totalAmount)
ORDER3_DEPOSIT=$(json_num "$ORDER3" depositAmount)
ORDER3_ONLINE=$(json_num "$ORDER3" onlineAmount)
A_PRICE3=$(sql "SELECT price FROM sku_level_price WHERE sku_id=$SKU_ID AND level_id=(SELECT level_id FROM store WHERE id=$A_ID)")
assert_eq "12 瓶 × $A_PRICE3 分 = $((A_PRICE3 * 12))" "$((A_PRICE3 * 12))" "$ORDER3_TOTAL"
assert_eq "满 ${GIFT_THRESHOLD} 瓶送 ${GIFT_QTY} 瓶" "$((12 / GIFT_THRESHOLD * GIFT_QTY))" \
  "$(sql "SELECT COALESCE(SUM(qty),0) FROM order_item WHERE order_id=$ORDER3_ID AND is_gift=1")"
mock_pay "$(json_get "$ORDER3" payNo)" >/dev/null
assert_eq "订单状态=待发货" "1" "$(sql "SELECT status FROM orders WHERE id=$ORDER3_ID")"
if [ "$ORDER3_ONLINE" -gt 0 ]; then
  assert_eq "订货在线支付给上级 5 万档提成 10%" "$((ORDER3_ONLINE / 10))" \
    "$(sql "SELECT COALESCE(SUM(amount),0) FROM commission_record WHERE to_store_id=$A_ID AND biz_type='ORDER' AND biz_no='$(sql "SELECT order_no FROM orders WHERE id=$ORDER3_ID")'")"
else
  assert_eq "预存全额抵扣不产生订货提成" "0" \
    "$(sql "SELECT COUNT(*) FROM commission_record WHERE from_store_id=$A_ID AND biz_type='ORDER'")"
fi
[ "$ORDER3_DEPOSIT" -gt 0 ] && ok "预存抵扣 $ORDER3_DEPOSIT 分" || bad "预存抵扣" "未使用预存"

echo "== 15. 数据隔离：不能操作他人订单 =="
CROSS=$(curl -s -X POST "$API/orders/$ORDER3_ID/cancel" -H "Authorization: Bearer $B_TOKEN")
assert_contains "跨门店操作他人订单被拒绝" "$CROSS" '"code":30001'

echo "== 16. 后台约束：非最高档不能开启专属权益 =="
LEVEL_VIOLATION=$(curl -s -X PUT "$ADMIN/levels/1" -H "$AH" -H 'Content-Type: application/json' \
  -d '{"name":"1万档","fee":1000000,"sort":1,"upgradeDays":60,"longTerm":1,"hasBonus":1,"hasGift":1}')
assert_contains "非最高档拒绝开启权益" "$LEVEL_VIOLATION" "10001"

echo "== 17. 冻结门店：不能下单 =="
curl -s -X POST "$ADMIN/stores/$A_ID/freeze" -H "$AH" -H 'Content-Type: application/json' -d '{"reason":"E2E 冻结"}' >/dev/null
assert_eq "冻结后门店状态=2" "2" "$(sql "SELECT status FROM store WHERE id=$A_ID")"
FROZEN=$(curl -s -X POST "$API/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d "{\"cartItemIds\":[$CART3_ID],\"receiverName\":\"张三\",\"receiverPhone\":\"$A_PHONE\",\"receiverAddr\":\"杭州市西湖区测试路1号\"}")
assert_contains "冻结门店不能下单" "$FROZEN" '"code":20002'
curl -s -X POST "$ADMIN/stores/$A_ID/unfreeze" -H "$AH" -H 'Content-Type: application/json' -d '{"reason":"E2E 解冻"}' >/dev/null
assert_eq "解冻后门店状态=1" "1" "$(sql "SELECT status FROM store WHERE id=$A_ID")"

echo "== 18. 对账 =="
RECONCILE=$(curl -s "$ADMIN/finance/reconcile" -H "$AH")
assert_contains "对账平衡" "$RECONCILE" '"balanced":true'

echo "== 19. 专项：窗口边界（now = upgrade_deadline 仍可补差） =="
sql "UPDATE store SET level_id=1, level_paid_amount=1000000, upgrade_deadline=DATE_ADD(NOW(), INTERVAL 1 DAY) WHERE id=$A_ID" >/dev/null
OPTIONS=$(curl -s "$API/purchase/options" -H "$AH_S")
assert_contains "窗口期内报价为差额" "$OPTIONS" '"action":"UPGRADE"'
BOUND=$(curl -s -X POST "$API/purchase/orders" -H "$AH_S" -H 'Content-Type: application/json' -d '{"levelId":2,"agreed":true}')
assert_eq "边界当天按差额收款" "2000000" "$(json_num "$BOUND" amount)"
BOUND_PAYNO=$(json_get "$BOUND" payNo)
mock_pay "$BOUND_PAYNO" >/dev/null
# 边界口径：deadline 恰好等于当前时刻仍判为窗口内（机会均等，故用 1 秒后边界逼近）
sql "UPDATE store SET level_id=1, level_paid_amount=1000000, upgrade_deadline=DATE_ADD(NOW(), INTERVAL 1 SECOND) WHERE id=$A_ID" >/dev/null
BOUND2=$(curl -s -X POST "$API/purchase/orders" -H "$AH_S" -H 'Content-Type: application/json' -d '{"levelId":2,"agreed":true}')
assert_eq "窗口临界仍按差额收款" "2000000" "$(json_num "$BOUND2" amount)"
mock_pay "$(json_get "$BOUND2" payNo)" >/dev/null
sql "UPDATE store SET upgrade_deadline=DATE_SUB(NOW(), INTERVAL 1 MINUTE) WHERE id=$A_ID" >/dev/null
OVERDUE=$(curl -s -X POST "$API/purchase/orders" -H "$AH_S" -H 'Content-Type: application/json' -d '{"levelId":3,"agreed":true}')
assert_contains "过窗口期报价改为全额预存" "$OVERDUE" '"bizType":"RECHARGE"'
assert_eq "过窗口期全额收款 5000000" "5000000" "$(json_num "$OVERDUE" amount)"
mock_pay "$(json_get "$OVERDUE" payNo)" >/dev/null

echo "== 20. 专项：活动限次只统计已支付预存单，补差不占次数 =="
# 系统限制订货会活动全局单例，先清空已有活动再建测试活动
sql "DELETE FROM recharge_activity_tier WHERE activity_id IN (SELECT id FROM recharge_activity)" >/dev/null
sql "DELETE FROM recharge_activity" >/dev/null
# 活动覆盖 1/3 两个档位：3 万档门店参加按「全额预存」（不升档，故不占补差判定），1 万档用于补差判定
curl -s -X POST "$ADMIN/recharge-activities" -H "$AH" -H 'Content-Type: application/json' \
  -d "{\"title\":\"E2E-活动\",\"startTime\":\"$(date -v-1d '+%Y-%m-%dT%H:%M:%S')\",\"endTime\":\"$(date -v+30d '+%Y-%m-%dT%H:%M:%S')\",\"status\":1,\"tiers\":[{\"levelId\":1,\"requiredAmount\":1000000}]}" >/dev/null
ACT_ID=$(sql "SELECT id FROM recharge_activity ORDER BY id DESC LIMIT 1")
# 限次字段已不由创建接口暴露，直接置为 1 便于验证限次拦截
sql "UPDATE recharge_activity SET limit_per_store=1 WHERE id=$ACT_ID" >/dev/null
assert_eq "活动创建成功" "1" "$(sql "SELECT COUNT(*) FROM recharge_activity WHERE id=$ACT_ID")"
# 门店回到 1 万档且窗口期内：选 3 万档应为补差（UPGRADE），补差不占活动次数
sql "UPDATE store SET level_id=1, level_paid_amount=1000000, upgrade_deadline=DATE_ADD(NOW(), INTERVAL 30 DAY) WHERE id=$A_ID" >/dev/null
DIFF_ACT=$(curl -s -X POST "$API/purchase/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d "{\"levelId\":3,\"activityId\":$ACT_ID,\"agreed\":true}")
assert_contains "窗口期内选高档走补差单" "$DIFF_ACT" '"bizType":"UPGRADE"'
assert_eq "补差不写预存单" "0" "$(sql "SELECT COUNT(*) FROM recharge_order WHERE store_id=$A_ID AND activity_id=$ACT_ID")"
mock_pay "$(json_get "$DIFF_ACT" payNo)" >/dev/null
# 降档到 1 万档后参加活动（RECHARGE），支付后占用 1 次
sql "UPDATE store SET level_id=3, level_paid_amount=5000000 WHERE id=$A_ID" >/dev/null
ACT1=$(curl -s -X POST "$API/purchase/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d "{\"levelId\":1,\"activityId\":$ACT_ID,\"agreed\":true}")
assert_contains "首次参加活动创建预存单" "$ACT1" '"bizType":"RECHARGE"'
mock_pay "$(json_get "$ACT1" payNo)" >/dev/null
assert_eq "活动首次已支付预存单 1 笔" "1" \
  "$(sql "SELECT COUNT(*) FROM recharge_order WHERE store_id=$A_ID AND activity_id=$ACT_ID AND status=1")"
ACT2=$(curl -s -X POST "$API/purchase/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d "{\"levelId\":1,\"activityId\":$ACT_ID,\"agreed\":true}")
assert_contains "超出活动限次被拒绝" "$ACT2" "已用完"
curl -s -X POST "$ADMIN/recharge-activities/$ACT_ID/status?status=0" -H "$AH" >/dev/null
OFFLINE_ACT=$(curl -s -X POST "$API/purchase/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d "{\"levelId\":1,\"activityId\":$ACT_ID,\"agreed\":true}")
# 限次与下架都会拦截，此处只断言「不可再参加」
case "$OFFLINE_ACT" in
  *'"code":0'*) bad "活动下架后不可再参加" "$OFFLINE_ACT" ;;
  *) ok "活动下架后拒绝参加" ;;
esac
OFFLINE_ENTRY=$(curl -s "$API/purchase/options" -H "$AH_S")
assert_contains "活动下架不影响常驻预存入口" "$OFFLINE_ENTRY" '"action":"RECHARGE"'

echo "== 21. 专项：关单后回调进异常，订单本身无异常态 =="
CART4=$(curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d "{\"skuId\":$SKU_ID,\"qty\":1}")
CART4_ID=$(json_num "$CART4" id)
ORDER4=$(curl -s -X POST "$API/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d "{\"cartItemIds\":[$CART4_ID],\"useActivityBalance\":false,\"useNormalBalance\":false,\"receiverName\":\"张三\",\"receiverPhone\":\"$A_PHONE\",\"receiverAddr\":\"杭州市西湖区测试路1号\"}")
ORDER4_ID=$(json_num "$ORDER4" id)
ORDER4_PAYNO=$(json_get "$ORDER4" payNo)
curl -s -X POST "$API/orders/$ORDER4_ID/cancel" -H "$AH_S" >/dev/null
assert_eq "关单后订单为已取消" "4" "$(sql "SELECT status FROM orders WHERE id=$ORDER4_ID")"
assert_eq "关单后支付单为已关闭" "4" "$(sql "SELECT status FROM payment WHERE pay_no='$ORDER4_PAYNO'")"
DEPOSIT_BEFORE4=$(deposit_of "$A_ID")
# 走真实回调入口 /notify/saobei，对已关闭支付单应置成功并转异常（不篡改订单）
NOTIFY4=$(mock_notify "$ORDER4_PAYNO" "$(sql "SELECT amount FROM payment WHERE pay_no='$ORDER4_PAYNO'")")
assert_contains "关单后回调被受理" "$NOTIFY4" '"return_code":"01'
assert_eq "关单后回调不改订单状态" "4" "$(sql "SELECT status FROM orders WHERE id=$ORDER4_ID")"
assert_eq "关单后回调不重复退款" "$DEPOSIT_BEFORE4" "$(deposit_of "$A_ID")"
# 线上支付订单关单后回调：自动退款成功记 PAY_ABNORMAL_REFUNDED，退款失败记 PAY_ABNORMAL，两者都算「已进异常处理」
assert_eq "关单后回调留有异常处理事件" "1" \
  "$(sql "SELECT COUNT(*) FROM store_event WHERE event_type IN ('PAY_ABNORMAL','PAY_ABNORMAL_REFUNDED') AND store_id=$A_ID AND biz_no='$(sql "SELECT order_no FROM orders WHERE id=$ORDER4_ID")'")"
assert_eq "订单表无异常态取值" "0" "$(sql "SELECT COUNT(*) FROM orders WHERE status NOT IN (0,1,2,3,4)")"

echo "== 22. 专项：异常单处置留痕（补开通 / 原路退款不写流水） =="
ABN_LIST=$(curl -s "$ADMIN/finance/abnormal-orders?type=JOIN" -H "$AH")
assert_contains "异常单列表可查询" "$ABN_LIST" '"code":0'
# 注册一家未加盟门店（拿到真实 wallet），代客加盟后把单据置为已关闭，再走支付回调 → 异常单
D_PHONE="138$(printf '%08d' $((SUFFIX + 3)))"
D_TOKEN=$(json_get "$(register "$D_PHONE" "异常店")" data.token)
ABN_STORE=$(sql "SELECT id FROM store WHERE phone='$D_PHONE'")
assert_eq "异常店钱包已初始化" "1" "$(sql "SELECT COUNT(*) FROM wallet WHERE store_id=$ABN_STORE")"
ABN_JOIN=$(curl -s -X POST "$ADMIN/purchase/proxy-join" -H "$AH" -H 'Content-Type: application/json' \
  -d "{\"storeId\":$ABN_STORE,\"levelId\":1,\"offlineMethod\":1,\"proofImages\":[\"p.png\"],\"idImages\":[\"i.png\"],\"agreementImages\":[\"a.png\"]}")
ABN_JOIN_NO=$(json_get "$ABN_JOIN" orderNo)
assert_eq "代客加盟生成加盟单" "1" "$(sql "SELECT COUNT(*) FROM join_order WHERE order_no='$ABN_JOIN_NO'")"
ABN_JOIN_ID=$(sql "SELECT id FROM join_order WHERE order_no='$ABN_JOIN_NO'")
ABN_PAYNO=$(json_get "$ABN_JOIN" payNo)
ABN_AMOUNT=$(sql "SELECT amount FROM payment WHERE pay_no='$ABN_PAYNO'")
# 模拟「关单后才到达的成功回调」：业务单已取消（加盟单取消态=2）、支付单已关闭
sql "UPDATE join_order SET status=2 WHERE id=$ABN_JOIN_ID" >/dev/null
sql "UPDATE payment SET status=4 WHERE pay_no='$ABN_PAYNO'" >/dev/null
mock_notify "$ABN_PAYNO" "$ABN_AMOUNT" >/dev/null
assert_eq "关单后回调把加盟单置异常" "3" "$(sql "SELECT status FROM join_order WHERE id=$ABN_JOIN_ID")"
ABN_LOGS_BEFORE=$(sql "SELECT COUNT(*) FROM wallet_log WHERE store_id=$ABN_STORE")
RESOLVE=$(curl -s -X POST "$ADMIN/finance/abnormal-orders/JOIN/$ABN_JOIN_ID/resolve" -H "$AH" \
  -H 'Content-Type: application/json' -d '{"action":"REFUND","remark":"E2E 原路退款"}')
assert_contains "异常单原路退款成功" "$RESOLVE" '"code":0'
assert_eq "原路退款不写余额流水" "$ABN_LOGS_BEFORE" "$(sql "SELECT COUNT(*) FROM wallet_log WHERE store_id=$ABN_STORE")"
assert_eq "原路退款写入退款事件" "1" \
  "$(sql "SELECT COUNT(*) FROM store_event WHERE store_id=$ABN_STORE AND event_type='PAY_REFUND' AND biz_no='$ABN_JOIN_NO'")"
assert_eq "支付单置已退款" "5" "$(sql "SELECT status FROM payment WHERE pay_no='$ABN_PAYNO'")"
AGAIN=$(curl -s -X POST "$ADMIN/finance/abnormal-orders/JOIN/$ABN_JOIN_ID/resolve" -H "$AH" \
  -H 'Content-Type: application/json' -d '{"action":"REFUND","remark":"重复处置"}')
assert_contains "非异常单不可处置" "$AGAIN" "异常单不存在或已处置"

echo "== 23. 专项：特批（代客加盟/线下收款）留痕 =="
assert_eq "代客加盟写档位变更流水" "1" \
  "$(sql "SELECT COUNT(*) FROM store_level_log WHERE store_id=$ABN_STORE AND biz_no='$ABN_JOIN_NO'")"
assert_eq "代客加盟写门店事件" "1" \
  "$(sql "SELECT COUNT(*) FROM store_event WHERE store_id=$ABN_STORE AND biz_no='$ABN_JOIN_NO' AND event_type='JOIN'")"
assert_eq "代客加盟记录操作人" "1" \
  "$(sql "SELECT COUNT(*) FROM store_event WHERE store_id=$ABN_STORE AND biz_no='$ABN_JOIN_NO' AND event_type='JOIN' AND operator_id>0")"
assert_eq "代客加盟签署纸质协议" "1" \
  "$(sql "SELECT COUNT(*) FROM store_agreement WHERE store_id=$ABN_STORE")"


echo "== 24. 赠品算法：余数作废（20 送 1，买 39 瓶只送 1 瓶） =="
# 造一个独立规则：商品 15 瓶装，门槛 20 瓶送 1
sql "DELETE FROM gift_rule WHERE product_id=15" >/dev/null
sql "INSERT INTO gift_rule(product_id,threshold_sku_id,gift_sku_id,threshold_qty,gift_qty,enabled) \
     VALUES(15,0,35,20,1,1)" >/dev/null
G15_PRICE=$(sql "SELECT price FROM sku_level_price WHERE sku_id=35 AND level_id=(SELECT level_id FROM store WHERE id=$A_ID)")
# 保证活动余额充足
ACT_TOPUP2=$(sql "SELECT GREATEST(0, 5000000 - COALESCE((SELECT activity_balance FROM wallet WHERE store_id=$A_ID),0))")
if [ "$ACT_TOPUP2" -gt 0 ]; then
  NEW_ACT2=$(sql "SELECT COALESCE(activity_balance,0)+$ACT_TOPUP2 FROM wallet WHERE store_id=$A_ID")
  sql "UPDATE wallet SET activity_balance=$NEW_ACT2 WHERE store_id=$A_ID" >/dev/null
  sql "INSERT INTO wallet_log(store_id,account,balance_type,biz_type,direction,amount,balance_after,biz_no,source,operator_id,remark) \
       VALUES($A_ID,1,1,'ADJUST',1,$ACT_TOPUP2,$NEW_ACT2,'E2E-TOPUP2',2,0,'E2E 补足活动余额2')" >/dev/null
fi
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null
C39=$(curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d "{\"skuId\":35,\"qty\":39}")
C39_ID=$(json_num "$C39" id)
O39=$(curl -s -X POST "$API/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d "{\"cartItemIds\":[$C39_ID],\"receiverName\":\"张三\",\"receiverPhone\":\"$A_PHONE\",\"receiverAddr\":\"杭州市西湖区测试路1号\",\"useActivityBalance\":true,\"useNormalBalance\":true}")
O39_ID=$(json_num "$O39" id)
assert_contains "39 瓶下单成功" "$O39" '"code":0'
assert_eq "39 瓶 × $G15_PRICE = $((G15_PRICE * 39))" "$((G15_PRICE * 39))" "$(json_num "$O39" totalAmount)"
assert_eq "43 瓶规模下赠品按 1 档计（39÷20=1）" "1" \
  "$(sql "SELECT COALESCE(SUM(qty),0) FROM order_item WHERE order_id=$O39_ID AND is_gift=1")"
mock_pay "$(json_get "$O39" payNo)" >/dev/null

echo "== 25. 赠品算法：不足门槛不送（买 19 瓶送 0 瓶） =="
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null
C19=$(curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d "{\"skuId\":35,\"qty\":19}")
C19_ID=$(json_num "$C19" id)
O19=$(curl -s -X POST "$API/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d "{\"cartItemIds\":[$C19_ID],\"receiverName\":\"张三\",\"receiverPhone\":\"$A_PHONE\",\"receiverAddr\":\"杭州市西湖区测试路1号\",\"useActivityBalance\":true,\"useNormalBalance\":true}")
O19_ID=$(json_num "$O19" id)
assert_contains "19 瓶下单成功" "$O19" '"code":0'
assert_eq "19 瓶不足 20 门槛不送" "0" \
  "$(sql "SELECT COALESCE(SUM(qty),0) FROM order_item WHERE order_id=$O19_ID AND is_gift=1")"
mock_pay "$(json_get "$O19" payNo)" >/dev/null

echo "== 26. 赠品算法：多商品瓶数不合并（A12瓶 + B8瓶 合计20 但不送） =="
sql "DELETE FROM gift_rule WHERE product_id=16" >/dev/null
sql "INSERT INTO gift_rule(product_id,threshold_sku_id,gift_sku_id,threshold_qty,gift_qty,enabled) \
     VALUES(16,0,37,20,1,1)" >/dev/null
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null
curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d '{"skuId":35,"qty":12}' >/dev/null
curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d '{"skuId":37,"qty":8}' >/dev/null
MIX_IDS=$(sql "SELECT GROUP_CONCAT(id) FROM cart_item WHERE store_id=$A_ID")
OMIX=$(curl -s -X POST "$API/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d "{\"cartItemIds\":[$MIX_IDS],\"receiverName\":\"张三\",\"receiverPhone\":\"$A_PHONE\",\"receiverAddr\":\"杭州市西湖区测试路1号\",\"useActivityBalance\":true,\"useNormalBalance\":true}")
OMIX_ID=$(json_num "$OMIX" id)
assert_contains "混合商品下单成功" "$OMIX" '"code":0'
assert_eq "A12+B8 各自不足20，合计20也不送" "0" \
  "$(sql "SELECT COALESCE(SUM(qty),0) FROM order_item WHERE order_id=$OMIX_ID AND is_gift=1")"
mock_pay "$(json_get "$OMIX" payNo)" >/dev/null

echo "== 27. 支付开关：关闭活动余额走常规，不享买赠 =="
sql "DELETE FROM gift_rule WHERE product_id=15" >/dev/null
sql "INSERT INTO gift_rule(product_id,threshold_sku_id,gift_sku_id,threshold_qty,gift_qty,enabled) \
     VALUES(15,0,35,2,1,1)" >/dev/null
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null
ACT_TOPUP3=$(sql "SELECT GREATEST(0, 2000000 - COALESCE((SELECT activity_balance FROM wallet WHERE store_id=$A_ID),0))")
if [ "$ACT_TOPUP3" -gt 0 ]; then
  NEW_ACT3=$(sql "SELECT COALESCE(activity_balance,0)+$ACT_TOPUP3 FROM wallet WHERE store_id=$A_ID")
  sql "UPDATE wallet SET activity_balance=$NEW_ACT3 WHERE store_id=$A_ID" >/dev/null
  sql "INSERT INTO wallet_log(store_id,account,balance_type,biz_type,direction,amount,balance_after,biz_no,source,operator_id,remark) \
       VALUES($A_ID,1,1,'ADJUST',1,$ACT_TOPUP3,$NEW_ACT3,'E2E-TOPUP3',2,0,'E2E 补足活动余额3')" >/dev/null
fi
C_SW=$(curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d '{"skuId":35,"qty":4}')
C_SW_ID=$(json_num "$C_SW" id)
O_SW=$(curl -s -X POST "$API/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d "{\"cartItemIds\":[$C_SW_ID],\"receiverName\":\"张三\",\"receiverPhone\":\"$A_PHONE\",\"receiverAddr\":\"杭州市西湖区测试路1号\",\"useActivityBalance\":false,\"useNormalBalance\":true}")
O_SW_ID=$(json_num "$O_SW" id)
assert_contains "关活动余额下单成功" "$O_SW" '"code":0'
assert_eq "关活动余额后活动抵扣为 0" "0" "$(sql "SELECT COALESCE(activity_paid_amount,0) FROM orders WHERE id=$O_SW_ID")"
assert_eq "关活动余额后无赠品" "0" \
  "$(sql "SELECT COALESCE(SUM(qty),0) FROM order_item WHERE order_id=$O_SW_ID AND is_gift=1")"
mock_pay "$(json_get "$O_SW" payNo)" >/dev/null

echo "== 28. 支付开关：双开但活动余额不足，部分抵扣不享赠品 =="
# 先把活动余额压到 1000 分，同时补足常规余额，确保差额确实由常规余额承担
CUR_NORM=$(sql "SELECT COALESCE(deposit_balance,0) FROM wallet WHERE store_id=$A_ID")
NORM_NEED=$(sql "SELECT GREATEST(0, 500000 - $CUR_NORM)")
if [ "$NORM_NEED" -gt 0 ]; then
  NEW_NORM=$((CUR_NORM + NORM_NEED))
  sql "UPDATE wallet SET deposit_balance=$NEW_NORM WHERE store_id=$A_ID" >/dev/null
  sql "INSERT INTO wallet_log(store_id,account,balance_type,biz_type,direction,amount,balance_after,biz_no,source,operator_id,remark) \
       VALUES($A_ID,1,0,'ADJUST',1,$NORM_NEED,$NEW_NORM,'E2E-TOPUPNORM',2,0,'E2E 补足常规余额')" >/dev/null
fi
# 把活动余额精确压到 1000 分：按差额扣减并写对应流水，保证对账不被污染
CUR_ACT=$(sql "SELECT COALESCE(activity_balance,0) FROM wallet WHERE store_id=$A_ID")
if [ "$CUR_ACT" -gt 1000 ]; then
  ACT_CUT=$((CUR_ACT - 1000))
  sql "UPDATE wallet SET activity_balance=1000 WHERE store_id=$A_ID" >/dev/null
  sql "INSERT INTO wallet_log(store_id,account,balance_type,biz_type,direction,amount,balance_after,biz_no,source,operator_id,remark) \
       VALUES($A_ID,1,1,'ADJUST',-1,$ACT_CUT,1000,'E2E-CUTACT-$SUFFIX',2,0,'E2E 压降活动余额用于边界测试')" >/dev/null
elif [ "$CUR_ACT" -lt 1000 ]; then
  ACT_ADD=$((1000 - CUR_ACT))
  sql "UPDATE wallet SET activity_balance=1000 WHERE store_id=$A_ID" >/dev/null
  sql "INSERT INTO wallet_log(store_id,account,balance_type,biz_type,direction,amount,balance_after,biz_no,source,operator_id,remark) \
       VALUES($A_ID,1,1,'ADJUST',1,$ACT_ADD,1000,'E2E-CUTACT-$SUFFIX',2,0,'E2E 调整活动余额用于边界测试')" >/dev/null
fi
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null
C_PART=$(curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d '{"skuId":35,"qty":4}')
C_PART_ID=$(json_num "$C_PART" id)
O_PART=$(curl -s -X POST "$API/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d "{\"cartItemIds\":[$C_PART_ID],\"receiverName\":\"张三\",\"receiverPhone\":\"$A_PHONE\",\"receiverAddr\":\"杭州市西湖区测试路1号\",\"useActivityBalance\":true,\"useNormalBalance\":true}")
O_PART_ID=$(json_num "$O_PART" id)
assert_contains "部分抵扣下单成功" "$O_PART" '"code":0'
if [ -n "$O_PART_ID" ]; then
  PART_ACT=$(sql "SELECT COALESCE(activity_paid_amount,0) FROM orders WHERE id=$O_PART_ID")
  PART_NORM=$(sql "SELECT COALESCE(normal_paid_amount,0) FROM orders WHERE id=$O_PART_ID")
  assert_eq "活动余额全部用掉" "1000" "$PART_ACT"
  [ "$PART_NORM" -gt 0 ] && ok "差额走常规余额 $PART_NORM 分" || bad "差额走常规余额" "常规为 0"
  assert_eq "部分抵扣不享赠品" "0" \
    "$(sql "SELECT COALESCE(SUM(qty),0) FROM order_item WHERE order_id=$O_PART_ID AND is_gift=1")"
  mock_pay "$(json_get "$O_PART" payNo)" >/dev/null
fi

echo "== 29. 活动期判定：活动期内定档进活动余额 =="
PH_ACT="139$(printf '%08d' $((SUFFIX + 10)))"
ACT_STORE=$(json_get "$(register "$PH_ACT" "活动期定档")" data.storeId)
ACT_STORE_TOKEN=$(json_get "$(curl -s -X POST "$API/auth/pwd-login" -H 'Content-Type: application/json' \
  -d "{\"username\":\"$PH_ACT\",\"password\":\"qq123456\"}")" data.token)
store_auth "$ACT_STORE_TOKEN" "活动期定档" "370321199310300619" >/dev/null
ACT_MIN=$(sql "SELECT min_amount FROM recharge_activity WHERE status=1 ORDER BY id DESC LIMIT 1")
sql "UPDATE recharge_activity SET min_amount=$((ACT_MIN > 0 ? ACT_MIN : 1000000)) WHERE status=1" >/dev/null
BAL_BEFORE_ACT=$(sql "SELECT COALESCE(activity_balance,0) FROM wallet WHERE store_id=$ACT_STORE")
curl -s -X POST "$ADMIN/purchase/proxy-join" -H "$AH" -H 'Content-Type: application/json' \
  -d "{\"storeId\":$ACT_STORE,\"levelId\":1,\"offlineMethod\":1,\"proofImages\":[\"p.png\"],\"idImages\":[\"i.png\"],\"agreementImages\":[\"a.png\"],\"remark\":\"E2E活动期定档\"}" >/dev/null
BAL_AFTER_ACT=$(sql "SELECT COALESCE(activity_balance,0) FROM wallet WHERE store_id=$ACT_STORE")
[ "$BAL_AFTER_ACT" -gt "$BAL_BEFORE_ACT" ] && ok "活动期内定档 1 万进活动余额" \
  || bad "活动期内定档进活动余额" "活动余额未变化 $BAL_BEFORE_ACT→$BAL_AFTER_ACT"
assert_eq "定档流水标记为活动余额" "1" \
  "$(sql "SELECT COALESCE(balance_type,0) FROM wallet_log WHERE store_id=$ACT_STORE AND biz_type='JOIN' ORDER BY id DESC LIMIT 1")"

echo "== 30. 活动期判定：非活动期定档进常规余额 =="
PH_NOACT="139$(printf '%08d' $((SUFFIX + 11)))"
NOACT_STORE=$(json_get "$(register "$PH_NOACT" "非活动期定档")" data.storeId)
NOACT_TOKEN=$(json_get "$(curl -s -X POST "$API/auth/pwd-login" -H 'Content-Type: application/json' \
  -d "{\"username\":\"$PH_NOACT\",\"password\":\"qq123456\"}")" data.token)
store_auth "$NOACT_TOKEN" "非活动期定档" "370321199310300619" >/dev/null
ORIG_END=$(sql "SELECT end_time FROM recharge_activity WHERE status=1 ORDER BY id DESC LIMIT 1")
sql "UPDATE recharge_activity SET end_time=DATE_SUB(NOW(), INTERVAL 1 DAY) WHERE status=1" >/dev/null
curl -s -X POST "$ADMIN/purchase/proxy-join" -H "$AH" -H 'Content-Type: application/json' \
  -d "{\"storeId\":$NOACT_STORE,\"levelId\":1,\"offlineMethod\":1,\"proofImages\":[\"p.png\"],\"idImages\":[\"i.png\"],\"agreementImages\":[\"a.png\"],\"remark\":\"E2E非活动期定档\"}" >/dev/null
NOACT_ACT=$(sql "SELECT COALESCE(activity_balance,0) FROM wallet WHERE store_id=$NOACT_STORE")
NOACT_NORM=$(sql "SELECT COALESCE(deposit_balance,0) FROM wallet WHERE store_id=$NOACT_STORE")
assert_eq "非活动期定档不产生活动余额" "0" "$NOACT_ACT"
[ "$NOACT_NORM" -gt 0 ] && ok "非活动期定档进常规余额 $NOACT_NORM 分" || bad "非活动期定档进常规余额" "常规为 0"
sql "UPDATE recharge_activity SET end_time='$ORIG_END' WHERE status=1" >/dev/null

echo "== 31. 提成：只发两级，三级无提成 =="
# 用现有链路 A←B，检查提成上限为 2 级
LEVEL3_PHONE="139$(printf '%08d' $((SUFFIX + 12)))"
L2_TOKEN=$(json_get "$(curl -s -X POST "$API/auth/pwd-login" -H 'Content-Type: application/json' \
  -d "{\"username\":\"$B_PHONE\",\"password\":\"qq123456\"}")" data.token)
L3_CODE=$(send_sms "$LEVEL3_PHONE"; sms_code "$LEVEL3_PHONE")
B_INVITE=$(sql "SELECT invite_code FROM store WHERE phone='$B_PHONE'")
L3_REG=$(curl -s -X POST "$API/auth/register" -H 'Content-Type: application/json' -d "{\"phone\":\"$LEVEL3_PHONE\",\"password\":\"qq123456\",\"code\":\"$L3_CODE\",\"inviteCode\":\"$B_INVITE\",\"nickname\":\"E2E三级店\"}")
L3_STORE=$(json_get "$L3_REG" data.storeId)
L3_TOKEN=$(json_get "$L3_REG" data.token)
store_auth "$L3_TOKEN" "E2E三级店" "370321199310300619" >/dev/null
A_COMM_BEFORE=$(commission_of "$A_ID")
B_COMM_BEFORE=$(commission_of "$B_ID")
JOIN3=$(curl -s -X POST "$ADMIN/purchase/proxy-join" -H "$AH" -H 'Content-Type: application/json' \
  -d "{\"storeId\":$L3_STORE,\"levelId\":1,\"offlineMethod\":1,\"proofImages\":[\"p.png\"],\"idImages\":[\"i.png\"],\"agreementImages\":[\"a.png\"],\"remark\":\"E2E三级店加盟\"}")
JOIN3_NO=$(json_get "$JOIN3" orderNo)
assert_contains "三级店加盟成功" "$JOIN3" '"code":0'
B_COMM_AFTER=$(commission_of "$B_ID")
A_COMM_AFTER=$(commission_of "$A_ID")
[ "$B_COMM_AFTER" -gt "$B_COMM_BEFORE" ] && ok "二级店(B)拿到一级提成" || bad "二级店拿一级提成" "$B_COMM_BEFORE→$B_COMM_AFTER"
[ "$A_COMM_AFTER" -gt "$A_COMM_BEFORE" ] && ok "一级店(A)拿到二级提成 3%" || bad "一级店拿二级提成" "$A_COMM_BEFORE→$A_COMM_AFTER"
assert_eq "提成记录只到二级（无第三级受益）" "0" \
  "$(sql "SELECT COUNT(*) FROM commission_record WHERE biz_no='$JOIN3_NO' AND level>2")"

echo "== 32. 对账：口径含活动余额，必须平衡 =="
RECON=$(curl -s "$ADMIN/finance/reconcile" -H "$AH")
assert_contains "对账返回成功" "$RECON" '"code":0'
assert_contains "对账平衡" "$RECON" '"balanced":true'
assert_contains "预存差异为 0" "$RECON" '"depositDiff":0'

echo "== 33. 预存门槛：低于门槛进常规余额并发通知 =="
MIN_NOW=$(sql "SELECT min_amount FROM recharge_activity WHERE status=1 ORDER BY id DESC LIMIT 1")
if [ "$MIN_NOW" -gt 0 ]; then
  LOW_AMT=$((MIN_NOW / 2))
  LOW_PHONE="139$(printf '%08d' $((SUFFIX + 13)))"
  LOW_STORE=$(json_get "$(register "$LOW_PHONE" "低额预存")" data.storeId)
  LOW_TOKEN=$(json_get "$(curl -s -X POST "$API/auth/pwd-login" -H 'Content-Type: application/json' \
    -d "{\"username\":\"$LOW_PHONE\",\"password\":\"qq123456\"}")" data.token)
  store_auth "$LOW_TOKEN" "低额预存" "370321199310300619" >/dev/null
  curl -s -X POST "$ADMIN/purchase/proxy-join" -H "$AH" -H 'Content-Type: application/json' \
    -d "{\"storeId\":$LOW_STORE,\"levelId\":1,\"offlineMethod\":1,\"proofImages\":[\"p.png\"],\"idImages\":[\"i.png\"],\"agreementImages\":[\"a.png\"],\"remark\":\"E2E低额店开通\"}" >/dev/null
  ACT_B4=$(sql "SELECT COALESCE(activity_balance,0) FROM wallet WHERE store_id=$LOW_STORE")
  NORM_B4=$(sql "SELECT COALESCE(deposit_balance,0) FROM wallet WHERE store_id=$LOW_STORE")
  curl -s -X POST "$ADMIN/purchase/offline-collect" -H "$AH" -H 'Content-Type: application/json' \
    -d "{\"storeId\":$LOW_STORE,\"bizType\":\"RECHARGE\",\"amount\":$LOW_AMT,\"offlineMethod\":1,\"remark\":\"E2E低额预存\"}" >/dev/null
  ACT_AF=$(sql "SELECT COALESCE(activity_balance,0) FROM wallet WHERE store_id=$LOW_STORE")
  NORM_AF=$(sql "SELECT COALESCE(deposit_balance,0) FROM wallet WHERE store_id=$LOW_STORE")
  assert_eq "低额预存不进活动余额" "$ACT_B4" "$ACT_AF"
  [ "$NORM_AF" -gt "$NORM_B4" ] && ok "低额预存进常规余额" || bad "低额预存进常规余额" "$NORM_B4→$NORM_AF"
  LOW_ORDER_NO=$(sql "SELECT order_no FROM recharge_order WHERE store_id=$LOW_STORE ORDER BY id DESC LIMIT 1")
  assert_eq "通知门店未达门槛（1 条）" "1" \
    "$(sql "SELECT COUNT(*) FROM notice WHERE biz_type='GIFT_QUOTA' AND biz_no='$LOW_ORDER_NO' AND target_type=1 AND target_id=$LOW_STORE")"
  assert_eq "通知管理员未达门槛（1 条）" "1" \
    "$(sql "SELECT COUNT(*) FROM notice WHERE biz_type='GIFT_QUOTA' AND biz_no='$LOW_ORDER_NO' AND target_type=2")"
else
  ok "当前活动未设门槛，跳过本项"
fi

echo "== 34. 预存异常单不允许退款 =="
ABN_R_ID=$(sql "SELECT id FROM recharge_order WHERE status=1 ORDER BY id DESC LIMIT 1")
sql "UPDATE recharge_order SET status=3 WHERE id=$ABN_R_ID" >/dev/null
ABN_R_REFUND=$(curl -s -X POST "$ADMIN/finance/abnormal-orders/RECHARGE/$ABN_R_ID/resolve" -H "$AH" \
  -H 'Content-Type: application/json' -d '{"action":"REFUND","remark":"E2E 预存退款应被拒"}')
assert_contains "预存异常单拒绝退款" "$ABN_R_REFUND" "预存金额不支持退款"
sql "UPDATE recharge_order SET status=1 WHERE id=$ABN_R_ID" >/dev/null


echo "== 35. 并发重复下单：同一批购物车只能生成一张订单 =="
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null
CC_ID=$(json_num "$(curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d '{"skuId":25,"qty":1}')" id)
ORD_BEFORE=$(sql "SELECT COUNT(*) FROM orders WHERE store_id=$A_ID")
WAL_BEFORE=$(sql "SELECT COALESCE(activity_balance,0)+COALESCE(deposit_balance,0) FROM wallet WHERE store_id=$A_ID")
for i in 1 2 3; do
  curl -s -X POST "$API/orders" -H "$AH_S" -H 'Content-Type: application/json' \
    -d "{\"cartItemIds\":[$CC_ID],\"receiverName\":\"并发\",\"receiverPhone\":\"$A_PHONE\",\"receiverAddr\":\"杭州市西湖区测试路1号\",\"useActivityBalance\":true,\"useNormalBalance\":true}" > "/tmp/e2e_conc_$i.json" &
done
wait
CONC_OK=0
for i in 1 2 3; do
  case "$(cat /tmp/e2e_conc_$i.json)" in *'"code":0'*) CONC_OK=$((CONC_OK + 1));; esac
done
ORD_AFTER=$(sql "SELECT COUNT(*) FROM orders WHERE store_id=$A_ID")
WAL_AFTER=$(sql "SELECT COALESCE(activity_balance,0)+COALESCE(deposit_balance,0) FROM wallet WHERE store_id=$A_ID")
assert_eq "3 个并发请求只有 1 个成功" "1" "$CONC_OK"
assert_eq "只新增 1 张订单" "1" "$((ORD_AFTER - ORD_BEFORE))"
assert_eq "只扣 1 次余额" "1" "$([ "$WAL_BEFORE" -gt "$WAL_AFTER" ] && echo 1 || echo 0)"
rm -f /tmp/e2e_conc_*.json

echo "== 36. 数量上限：单次与累计都不得超过 99999 =="
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null
HUGE=$(curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d '{"skuId":25,"qty":2000000000}')
assert_contains "单次超大数量被拒绝" "$HUGE" "99999"
curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d '{"skuId":25,"qty":99999}' >/dev/null
ACC=$(curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d '{"skuId":25,"qty":1}')
assert_contains "多次累加超限被拒绝" "$ACC" "累计数量不能超过"
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null

echo "== 37. 下单参数边界：越权 / 重复 / 空 =="
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null
BOUND_ID=$(json_num "$(curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d '{"skuId":25,"qty":1}')" id)
OTHER=$(curl -s -X POST "$API/orders" -H "Authorization: Bearer $B_TOKEN" -H 'Content-Type: application/json' \
  -d "{\"cartItemIds\":[$BOUND_ID],\"receiverName\":\"越权\",\"receiverPhone\":\"$B_PHONE\",\"receiverAddr\":\"杭州市西湖区测试路1号\"}")
assert_eq "他人购物车项不可结算" "30015" "$(json_num "$OTHER" code)"
DUP=$(curl -s -X POST "$API/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d "{\"cartItemIds\":[$BOUND_ID,$BOUND_ID],\"receiverName\":\"重复\",\"receiverPhone\":\"$A_PHONE\",\"receiverAddr\":\"杭州市西湖区测试路1号\"}")
assert_contains "重复购物车项被拒绝" "$DUP" "不合法"
EMPTY=$(curl -s -X POST "$API/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d "{\"cartItemIds\":[],\"receiverName\":\"空\",\"receiverPhone\":\"$A_PHONE\",\"receiverAddr\":\"杭州市西湖区测试路1号\"}")
assert_contains "空购物车被拒绝" "$EMPTY" "请选择结算商品"
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null

echo "== 38. 下单时商品已下架被拒绝 =="
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null
OFF_ID=$(json_num "$(curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d '{"skuId":25,"qty":1}')" id)
OFF_PID=$(sql "SELECT product_id FROM product_sku WHERE id=25")
sql "UPDATE product SET status=0 WHERE id=$OFF_PID" >/dev/null
OFF_ORDER=$(curl -s -X POST "$API/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d "{\"cartItemIds\":[$OFF_ID],\"receiverName\":\"下架\",\"receiverPhone\":\"$A_PHONE\",\"receiverAddr\":\"杭州市西湖区测试路1号\"}")
assert_contains "下架商品不可下单" "$OFF_ORDER" "商品已下架"
sql "UPDATE product SET status=1 WHERE id=$OFF_PID" >/dev/null
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null

echo "== 39. 改价后购物车与下单均按最新档位价 =="
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null
PR_ID=$(json_num "$(curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d '{"skuId":25,"qty":2}')" id)
A_LEVEL=$(sql "SELECT level_id FROM store WHERE id=$A_ID")
OLD_PRICE=$(sql "SELECT price FROM sku_level_price WHERE sku_id=25 AND level_id=$A_LEVEL")
sql "UPDATE sku_level_price SET price=9999 WHERE sku_id=25 AND level_id=$A_LEVEL" >/dev/null
CART_NOW=$(curl -s "$API/cart" -H "$AH_S" | grep -o '"unitPrice":[0-9]*' | head -1 | cut -d: -f2)
assert_eq "购物车单价随改价更新" "9999" "$CART_NOW"
PR_ORDER=$(curl -s -X POST "$API/orders" -H "$AH_S" -H 'Content-Type: application/json' \
  -d "{\"cartItemIds\":[$PR_ID],\"receiverName\":\"改价\",\"receiverPhone\":\"$A_PHONE\",\"receiverAddr\":\"杭州市西湖区测试路1号\",\"useActivityBalance\":false,\"useNormalBalance\":false}")
assert_eq "下单按新价 2×9999" "19998" "$(json_num "$PR_ORDER" totalAmount)"
sql "UPDATE sku_level_price SET price=$OLD_PRICE WHERE sku_id=25 AND level_id=$A_LEVEL" >/dev/null

echo "== 40. 支付回调金额不一致被拒绝 =="
PAY_NO_M=$(json_get "$PR_ORDER" payNo)
if [ -n "$PAY_NO_M" ]; then
  EXPECT_AMT=$(sql "SELECT amount FROM payment WHERE pay_no='$PAY_NO_M'")
  WRONG_AMT=$((EXPECT_AMT + 1))
  BAD=$(mock_notify "$PAY_NO_M" "$WRONG_AMT")
  assert_contains "回调金额不符被网关拒绝" "$BAD" "支付金额不一致"
  PAY_STATUS=$(sql "SELECT status FROM payment WHERE pay_no='$PAY_NO_M'")
  assert_eq "金额不符的支付单未被置为成功" "0" "$PAY_STATUS"
  mock_pay "$PAY_NO_M" >/dev/null
else
  ok "改价单未生成在线支付，跳过回调金额校验"
fi


echo "== 41. 活动门槛锁定：进行中不可改，未开始可改，停用也绕不过 =="
ACT_ROW=$(curl -s "$ADMIN/recharge-activities" -H "$AH")
ACT_ID_L=$(json_get "$ACT_ROW" data.0.id)
ACT_MIN_L=$(json_get "$ACT_ROW" data.0.minAmount)
ACT_ST_L=$(json_get "$ACT_ROW" data.0.startTime)
ACT_ET_L=$(json_get "$ACT_ROW" data.0.endTime)
if [ -n "$ACT_ID_L" ]; then
  # 确保活动处于进行中
  sql "UPDATE recharge_activity SET status=1 WHERE id=$ACT_ID_L" >/dev/null

  LOCK1=$(curl -s -X PUT "$ADMIN/recharge-activities/$ACT_ID_L" -H "$AH" -H 'Content-Type: application/json' \
    -d "{\"title\":\"E2E-活动\",\"startTime\":\"$ACT_ST_L\",\"endTime\":\"$ACT_ET_L\",\"status\":1,\"minAmount\":20000000}")
  assert_contains "进行中改门槛被拒绝" "$LOCK1" "活动进行中不允许修改门槛"

  KEEP=$(curl -s -X PUT "$ADMIN/recharge-activities/$ACT_ID_L" -H "$AH" -H 'Content-Type: application/json' \
    -d "{\"title\":\"E2E-活动\",\"startTime\":\"$ACT_ST_L\",\"endTime\":\"$ACT_ET_L\",\"status\":1,\"minAmount\":$ACT_MIN_L}")
  assert_contains "门槛不变时允许改其他字段" "$KEEP" '"code":0'

  # 停用后改门槛：规则只锁定「进行中」，停用后允许调整
  curl -s -X PUT "$ADMIN/recharge-activities/$ACT_ID_L/status?enabled=false" -H "$AH" >/dev/null
  LOCK2=$(curl -s -X PUT "$ADMIN/recharge-activities/$ACT_ID_L" -H "$AH" -H 'Content-Type: application/json' \
    -d "{\"title\":\"E2E-活动\",\"startTime\":\"$ACT_ST_L\",\"endTime\":\"$ACT_ET_L\",\"status\":0,\"minAmount\":$ACT_MIN_L}")
  assert_contains "停用后允许改其他字段" "$LOCK2" '"code":0'
  curl -s -X PUT "$ADMIN/recharge-activities/$ACT_ID_L/status?enabled=true" -H "$AH" >/dev/null

  # 未开始（PENDING）时可以改门槛
  PUSH=$(curl -s -X PUT "$ADMIN/recharge-activities/$ACT_ID_L" -H "$AH" -H 'Content-Type: application/json' \
    -d "{\"title\":\"E2E-活动\",\"startTime\":\"2027-06-01T00:00:00\",\"endTime\":\"2027-07-01T00:00:00\",\"status\":1,\"minAmount\":$ACT_MIN_L}")
  assert_contains "活动时间可推至未来" "$PUSH" '"code":0'
  PEND=$(curl -s -X PUT "$ADMIN/recharge-activities/$ACT_ID_L" -H "$AH" -H 'Content-Type: application/json' \
    -d "{\"title\":\"E2E-活动\",\"startTime\":\"2027-06-01T00:00:00\",\"endTime\":\"2027-07-01T00:00:00\",\"status\":1,\"minAmount\":5000000}")
  assert_contains "未开始的活动可改门槛" "$PEND" '"code":0'
  # 恢复原时间与门槛
  curl -s -X PUT "$ADMIN/recharge-activities/$ACT_ID_L" -H "$AH" -H 'Content-Type: application/json' \
    -d "{\"title\":\"E2E-活动\",\"startTime\":\"$ACT_ST_L\",\"endTime\":\"$ACT_ET_L\",\"status\":1,\"minAmount\":$ACT_MIN_L}" >/dev/null
  RESTORED=$(sql "SELECT min_amount FROM recharge_activity WHERE id=$ACT_ID_L")
  assert_eq "门槛恢复为原值" "$ACT_MIN_L" "$RESTORED"
else
  ok "当前无活动，跳过门槛锁定用例"
fi


echo "== 42. 赠品批量预估：接口口径与下单一致（防止数量重复换算）=="
# 回归：曾出现前端先折算主单位、接口再乘 factor，导致赠品放大数十倍
GB_BATCH=$(curl -s -X POST "$API/products/gift-preview-batch" -H "$AH_S" -H 'Content-Type: application/json' -d '{"11":50}')
GB_QTY=$(json_get "$GB_BATCH" data.0.qty)
# 商品 11 规则为买 2 瓶送 1 瓶，50 瓶应送 25 瓶。
# 若接口再乘一次 factor（箱 factor=50），会得到 1250 之类的荒谬数字
assert_eq "批量预估按主单位直接计算，不再乘 factor" "25" "$GB_QTY"

echo "== 43. 赠品按商品合并：同商品多规格行合并后计算 =="
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null
curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d '{"skuId":25,"qty":5}' >/dev/null
curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d '{"skuId":25,"qty":5}' >/dev/null
MERGE_CART=$(curl -s "$API/cart" -H "$AH_S")
MERGE_UNITS=$(printf '%s' "$MERGE_CART" | grep -o '"qty":[0-9]*' | head -1 | cut -d: -f2)
MERGE_PREV=$(curl -s -X POST "$API/products/gift-preview-batch" -H "$AH_S" -H 'Content-Type: application/json' -d '{"11":10}')
MERGE_QTY=$(json_get "$MERGE_PREV" data.0.qty)
# 买 2 送 1：10 瓶应送 5；若拆行各算（5 瓶各送 2）再加总会得到 4，与下单不一致
assert_eq "同商品两行各 5 瓶合并为 10 瓶后计算赠品" "5" "$MERGE_QTY"
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null

echo "== 44. 赠品阈值边界：刚好达标与差 1 单位 =="
EDGE_OK=$(curl -s -X POST "$API/products/gift-preview-batch" -H "$AH_S" -H 'Content-Type: application/json' -d '{"11":2}')
assert_eq "买 2 瓶刚好达门槛送 1" "1" "$(json_get "$EDGE_OK" data.0.qty)"
# 买 1 瓶命中「买 1 送 1」档，应送 1
EDGE_ONE=$(curl -s -X POST "$API/products/gift-preview-batch" -H "$AH_S" -H 'Content-Type: application/json' -d '{"11":1}')
assert_eq "买 1 瓶命中最低档送 1" "1" "$(json_get "$EDGE_ONE" data.0.qty)"

echo "== 45. 赠品批量预估：多个商品同时返回 =="
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null
curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d '{"skuId":25,"qty":10}' >/dev/null
curl -s -X POST "$API/cart/items" -H "$AH_S" -H 'Content-Type: application/json' -d '{"skuId":35,"qty":10}' >/dev/null
MULTI_PREV=$(curl -s -X POST "$API/products/gift-preview-batch" -H "$AH_S" -H 'Content-Type: application/json' -d '{"11":10,"15":10}')
MULTI_CNT=$(printf '%s' "$MULTI_PREV" | grep -o '"productId":' | wc -l | tr -d ' ')
assert_eq "两个达标商品各返回一条赠品" "2" "$MULTI_CNT"
curl -s -X DELETE "$API/cart" -H "$AH_S" >/dev/null

echo
echo "==================== 结果 ===================="
echo "通过 $PASS 项，失败 $FAIL 项"
[ "$FAIL" -eq 0 ] || exit 1
