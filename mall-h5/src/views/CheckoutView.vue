<template>
  <div class="page checkout-page">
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

        <!-- 仅在「活动余额开关打开 且 活动余额足额支付本单」时展示预计赠品，其余情况不提示 -->
        <div v-if="giftLines.length && giftEligible" class="gift-box">
          <div class="gift-title">预计赠品（以实际结算为准，随主货发出，不计金额）</div>
          <div v-for="(gift, index) in giftLines" :key="index" class="gift-line">
            <span class="gift-name">{{ gift.productName }} · {{ gift.specName }}</span>
            <span class="gift-qty">× {{ gift.qty }}</span>
            <span class="tag-gift">赠品</span>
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
              <span v-if="giftEligible" class="balance-tag tag-activity">享买赠</span>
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
        <div v-if="giftEligible" class="deduct-tip deduct-tip--gift">
          <van-icon name="gift-o" />
          <span>本单全额使用活动余额支付，享受买赠</span>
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
// 买赠条件：活动余额开关打开，且活动余额足额付清本单（不动用常规余额、无在线支付）
const giftEligible = computed(() =>
  useActivity.value
  && fromActivity.value > 0
  && fromNormal.value === 0
  && onlineAmount.value === 0
);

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
  // 按商品在购物车中的出现顺序排列，保证多条赠品展示顺序稳定
  const order = new Map();
  items.value.forEach((it, i) => {
    if (!order.has(it.productId)) order.set(it.productId, i);
  });
  return Array.from(map.values())
    .sort((a, b) => (order.get(a.productId) ?? 999) - (order.get(b.productId) ?? 999));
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

/**
 * 预估赠品。算法必须与后端 OrderService.create() 保持一致：
 * 后端把所有规格行折算成主单位后「按商品合并」(productBottles.merge)，
 * 再对每个商品统一计算赠品。
 * 若这里逐行调用，同一商品拆成多个规格行时会被拆开计算，
 * 可能出现结算页少显示赠品、下单后实际多送的情况。
 */
async function loadGifts() {
  // 1. 按商品汇总主单位数量（与后端 productBottles 一致）
  const bottlesByProduct = new Map();
  const nameByProduct = new Map();
  items.value.forEach((item) => {
    const bottles = (item.factor || 1) * (item.qty || 0);
    bottlesByProduct.set(item.productId, (bottlesByProduct.get(item.productId) || 0) + bottles);
    if (!nameByProduct.has(item.productId)) nameByProduct.set(item.productId, item.productName);
  });

  // 2. 每个商品按其汇总数量请求一次预览
  const collected = [];
  for (const [productId, bottles] of bottlesByProduct) {
    if (bottles <= 0) continue;
    const sample = items.value.find((it) => it.productId === productId);
    if (!sample) continue;
    try {
      const result = await productApi.giftPreview(productId, sample.skuId, bottles);
      (result || []).forEach((gift) => {
        collected.push({ ...gift, productName: nameByProduct.get(productId) });
      });
    } catch (e) {
      // 无赠品或未达门槛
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
      message: '余额已全额抵扣，订单进入待发货状态。',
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
  /* 无导航栏，页面内容为首个元素，让出状态栏/刘海安全区 */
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
  display: flex;
  align-items: baseline;
  gap: 6px;
  font-size: 13px;
  padding: 3px 0;
}

/* 多条赠品时用细分隔线区分，避免糊在一起 */
.gift-line + .gift-line {
  border-top: 1px dashed rgba(255, 125, 0, 0.18);
}

.gift-name {
  flex: 1;
  min-width: 0;
  word-break: break-all;
}

.gift-qty {
  flex: 0 0 auto;
  font-weight: 600;
  color: #d97706;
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
