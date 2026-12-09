<template>
  <div class="page checkout-page">
    <PageHeader title="确认订单" />

    <div class="page-body">
      <div v-if="eligibility && !eligibility.canOrder" class="card warn-card">
        <van-icon name="warning-o" />
        <span>{{ eligibility.reason || '当前不可下单' }}</span>
        <van-button size="mini" type="primary" round @click="goFix">去处理</van-button>
      </div>

      <div class="card">
        <div class="card-title">收货信息</div>
        <van-field v-model="form.receiverName" label="收货人" placeholder="请输入收货人" maxlength="32" />
        <van-field v-model="form.receiverPhone" label="手机号" type="tel" maxlength="20" placeholder="请输入收货手机号" />
        <van-field
          v-model="form.receiverAddr"
          label="收货地址"
          type="textarea"
          rows="2"
          autosize
          maxlength="255"
          placeholder="请输入详细收货地址"
        />
      </div>

      <div class="card">
        <div class="card-title">商品清单</div>
        <div v-for="item in items" :key="item.id" class="line-item">
          <div class="cover-box">
            <img v-if="item.cover" :src="item.cover" :alt="item.productName" />
            <span v-else>暂无</span>
          </div>
          <div class="line-info">
            <div class="row-2">{{ item.productName }}</div>
            <div class="muted small">{{ item.specName }} × {{ item.qty }}</div>
          </div>
          <span class="money">{{ fenToYuan(item.amount) }}</span>
        </div>

        <div v-if="giftLines.length && giftEligible" class="gift-box">
          <div class="gift-title">预计赠品（以实际结算为准，随主货发出，不计金额）</div>
          <div v-for="(gift, index) in giftLines" :key="index" class="gift-line">
            {{ gift.productName }} · {{ gift.specName }} × {{ gift.qty }} 瓶
            <span class="tag-gift">赠品</span>
          </div>
        </div>
        <div v-else-if="giftLines.length && !giftEligible" class="gift-box gift-box--off">
          <div class="gift-title gift-title--off">本单不享赠品</div>
          <div class="gift-off-desc">
            若全额使用活动余额支付，本单预计可获赠
            {{ giftLines.map((g) => `${g.productName} ${g.qty} 瓶`).join('、') }}
          </div>
        </div>
      </div>

      <div class="card">
        <div class="card-title">支付方式</div>
        <div class="pay-switch">
          <div class="switch-row">
            <div class="switch-info">
              <div class="switch-name">活动余额</div>
              <div class="muted small">可用 ¥{{ fenToYuan(activityBalance) }}</div>
            </div>
            <van-switch v-model="useActivity" size="20" :disabled="activityBalance <= 0" />
          </div>
          <div class="switch-row">
            <div class="switch-info">
              <div class="switch-name">常规余额</div>
              <div class="muted small">可用 ¥{{ fenToYuan(depositBalance) }}</div>
            </div>
            <van-switch v-model="useNormal" size="20" :disabled="depositBalance <= 0" />
          </div>
          <div class="pay-hint">按「活动余额 → 常规余额 → 微信支付」顺序抵扣，不足部分自动走微信支付</div>
        </div>
      </div>

      <div class="card">
        <div class="amount-lines">
          <div class="flex-between"><span class="muted">商品合计</span><span>¥{{ fenToYuan(totalAmount) }}</span></div>
          <div v-if="fromActivity > 0" class="flex-between">
            <span class="muted">
              活动余额抵扣
              <span class="balance-tag tag-activity">享买赠</span>
            </span>
            <span>-¥{{ fenToYuan(fromActivity) }}</span>
          </div>
          <div v-if="fromNormal > 0" class="flex-between">
            <span class="muted">常规余额抵扣</span>
            <span>-¥{{ fenToYuan(fromNormal) }}</span>
          </div>
          <div v-if="onlineAmount > 0" class="flex-between">
            <span class="muted">微信支付</span>
            <span class="money">{{ fenToYuan(onlineAmount) }}</span>
          </div>
        </div>
        <div class="deduct-tip" :class="{ 'deduct-tip--gift': giftEligible }">
          <van-icon :name="giftEligible ? 'gift-o' : 'info-o'" />
          <span>{{ deductTipText }}</span>
        </div>
        <div class="freight-tip" :class="{ 'freight-tip--free': freeShipping }">
          <van-icon :name="freeShipping ? 'passed' : 'info-o'" />
          <span>{{ freightText }}</span>
        </div>
      </div>
    </div>

    <div class="footer-bar">
      <div class="grow total">
        应付 <span class="money">{{ fenToYuan(onlineAmount) }}</span>
      </div>
      <van-button type="primary" round :loading="submitting" :disabled="!items.length" @click="submit">
        提交订单
      </van-button>
    </div>
  </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref } from 'vue';
import { useRoute, useRouter } from 'vue-router';
import { showDialog, showToast } from 'vant';
import PageHeader from '../components/PageHeader.vue';
import { cartApi, orderApi, productApi, walletApi } from '../api';
import { useCartStore } from '../stores/cart';
import { useUserStore } from '../stores/user';
import { fenToYuan } from '../utils/format';
import { assertPayAllowed } from '../utils/pay';

const route = useRoute();
const router = useRouter();
const user = useUserStore();
const cart = useCartStore();

const items = ref([]);
const gifts = ref([]);
const depositBalance = ref(0);
const activityBalance = ref(0);
const eligibility = ref(null);
const submitting = ref(false);
const form = reactive({
  receiverName: '',
  receiverPhone: '',
  receiverAddr: ''
});

const totalAmount = computed(() => items.value.reduce((sum, item) => sum + (item.amount || 0), 0));
// 支付开关：门店分别选择是否动用活动余额、常规余额；勾选后按「活动 → 常规 → 微信」顺序抵扣
const useActivity = ref(true);
const useNormal = ref(true);
const fromActivity = computed(() =>
  useActivity.value ? Math.min(totalAmount.value, activityBalance.value) : 0
);
const fromNormal = computed(() => {
  if (!useNormal.value) return 0;
  const remain = totalAmount.value - fromActivity.value;
  return Math.min(remain, depositBalance.value);
});
const depositAmount = computed(() => fromActivity.value + fromNormal.value);
const onlineAmount = computed(() => Math.max(totalAmount.value - depositAmount.value, 0));
// 只有全额活动余额付清才享买赠
const giftEligible = computed(() =>
  fromActivity.value > 0 && fromNormal.value === 0 && onlineAmount.value === 0
);
const deductTipText = computed(() => {
  if (giftEligible.value) {
    return '本单全额使用活动余额支付，享受买赠';
  }
  if (fromActivity.value > 0) {
    // 活动余额已用满仍不够：说明余额本身覆盖不了本单
    if (fromActivity.value >= activityBalance.value) {
      const gap = totalAmount.value - fromActivity.value;
      const parts = [];
      if (fromNormal.value > 0) parts.push('常规余额');
      if (onlineAmount.value > 0) parts.push('微信支付');
      const payer = parts.length ? parts.join('、') : '其他方式';
      return `活动余额不足 ¥${fenToYuan(gap)}，本单由${payer}补足，不享受买赠`;
    }
    // 活动余额够但关掉了常规/活动开关，或动用了常规余额
    return '本单未全额使用活动余额支付，不享受买赠；仅使用活动余额全额支付可享赠品';
  }
  if (useActivity.value === false && activityBalance.value > 0) {
    return '本单未使用活动余额，不享受买赠；开启活动余额并全额支付可享赠品';
  }
  return '本单未使用活动余额，不享受买赠';
});

// 运费规则：订单金额满 5000 元包邮，未满由门店自理
const FREE_SHIPPING_THRESHOLD = 500000; // 分
const freeShipping = computed(() => totalAmount.value >= FREE_SHIPPING_THRESHOLD);
const freightText = computed(() => {
  if (freeShipping.value) {
    return '本单已满 5000 元，包邮';
  }
  const gap = FREE_SHIPPING_THRESHOLD - totalAmount.value;
  return `本单未满 5000 元，运费自理；再订 ¥${fenToYuan(gap)} 可包邮`;
});

const giftLines = computed(() => {
  const map = new Map();
  gifts.value.forEach((gift) => {
    const key = `${gift.productId}-${gift.skuId}`;
    const exists = map.get(key);
    if (exists) exists.qty += gift.qty;
    else map.set(key, { ...gift });
  });
  return Array.from(map.values());
});

onMounted(async () => {
  const ids = String(route.query.ids || '').split(',').map((v) => Number(v)).filter(Boolean);
  try {
    const [cartItems, walletData] = await Promise.all([cartApi.list(), walletApi.wallet()]);
    items.value = (cartItems || []).filter((item) => ids.includes(item.id));
    depositBalance.value = walletData.depositBalance || 0;
    activityBalance.value = walletData.activityBalance || 0;
    if (!items.value.length) {
      showToast('结算商品已失效');
      router.replace('/cart');
      return;
    }
    form.receiverName = (user.profile && user.profile.name) || '';
    form.receiverPhone = (user.profile && user.profile.phone) || '';
    form.receiverAddr = '';
    eligibility.value = await user.loadEligibility();
    loadGifts();
  } catch (e) {
    // 错误已提示
  }
});

async function loadGifts() {
  const collected = [];
  for (const item of items.value) {
    try {
      const result = await productApi.giftPreview(item.productId, item.skuId, item.qty);
      (result || []).forEach((gift) => {
        collected.push({ ...gift, productName: item.productName });
      });
    } catch (e) {
      // 无赠品或非最高档位
    }
  }
  gifts.value = collected;
}

function goFix() {
  if (!user.authed) router.push('/profile');
  else router.push('/purchase');
}

async function submit() {
  if (eligibility.value && !eligibility.value.canOrder) {
    showToast(eligibility.value.reason || '当前不可下单');
    return;
  }
  if (!form.receiverName.trim() || !form.receiverPhone.trim() || !form.receiverAddr.trim()) {
    showToast('请填写完整收货信息');
    return;
  }
  if (onlineAmount.value > 0 && !assertPayAllowed()) return;

  submitting.value = true;
  try {
    const order = await orderApi.create({
      cartItemIds: items.value.map((item) => item.id),
      receiverName: form.receiverName.trim(),
      receiverPhone: form.receiverPhone.trim(),
      receiverAddr: form.receiverAddr.trim(),
      useActivityBalance: useActivity.value,
      useNormalBalance: useNormal.value
    });
    cart.refresh().catch(() => {});
    if (order.payNo) {
      router.replace({ path: `/pay/${order.payNo}`, query: { orderId: order.id, amount: order.onlineAmount } });
      return;
    }
    await showDialog({
      title: '下单成功',
      message: '预存余额已全额抵扣，订单进入待发货状态。',
      confirmButtonText: '查看订单'
    });
    router.replace(`/orders/${order.id}`);
  } catch (e) {
    // 错误已提示
  } finally {
    submitting.value = false;
  }
}
</script>

<style scoped>
.balance-tag {
  display: inline-block;
  margin-left: 4px;
  padding: 0 5px;
  border-radius: 3px;
  font-size: 10px;
  line-height: 15px;
  vertical-align: 1px;
}

.tag-activity {
  background: #fff3e0;
  color: #d97706;
}

.deduct-tip {
  display: flex;
  align-items: flex-start;
  gap: 5px;
  margin-top: 10px;
  padding: 9px 11px;
  border-radius: 8px;
  background: #f4f6f8;
  font-size: 12px;
  line-height: 1.5;
  color: #5b6b7d;
}

.deduct-tip--gift {
  background: #fff3e0;
  color: #b45309;
}

.freight-tip {
  display: flex;
  align-items: flex-start;
  gap: 5px;
  margin-top: 10px;
  padding: 9px 11px;
  border-radius: 8px;
  background: #fff7e6;
  font-size: 12px;
  line-height: 1.5;
  color: #b26a00;
}

.freight-tip--free {
  background: var(--brand-soft, #edf4ea);
  color: var(--brand, #326940);
}

.checkout-page {
  padding-bottom: 90px;
}

.warn-card {
  display: flex;
  align-items: center;
  gap: 8px;
  color: #ed6a0c;
  background: #fff8ef;
}

.line-item {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 8px 0;
  border-bottom: 1px solid #f4f5f7;
}

.line-item:last-child {
  border-bottom: none;
}

.line-info {
  flex: 1;
  min-width: 0;
}

.gift-box {
  margin-top: 10px;
  background: #fff7ef;
  border-radius: 8px;
  padding: 10px;
}

.gift-title {
  font-size: 12px;
  color: #ff7d00;
  margin-bottom: 4px;
}

.gift-line {
  font-size: 13px;
  padding: 2px 0;
}

.gift-box--off {
  background: #f6f7f9;
}

.gift-title--off {
  color: #909aab;
}

.gift-off-desc {
  font-size: 12px;
  line-height: 1.6;
  color: #7a8597;
}

.pay-switch {
  padding: 2px 0;
}

.switch-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 10px 0;
  border-bottom: 1px solid #f4f5f7;
}

.switch-row:last-of-type {
  border-bottom: none;
}

.switch-info {
  min-width: 0;
}

.switch-name {
  font-size: 14px;
  color: var(--text-1, #1f2733);
}

.pay-hint {
  margin-top: 6px;
  padding: 8px 10px;
  border-radius: 8px;
  background: #f4f6f8;
  font-size: 12px;
  line-height: 1.5;
  color: #5b6b7d;
}

.amount-lines {
  padding: 8px 4px 2px;
  display: flex;
  flex-direction: column;
  gap: 8px;
  font-size: 13px;
}

.total {
  font-size: 13px;
}
</style>
