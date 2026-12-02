<template>
  <div class="perf-page">
    <van-nav-bar title="团队业绩" left-arrow @click-left="router.back()" />

    <div class="body">
      <van-cell-group inset class="filter">
        <van-cell title="结算月份" :value="month || '全部月份'" is-link @click="showMonth = true" />
      </van-cell-group>

      <van-tabs v-model:active="tab" sticky offset-top="46" color="#326940">
        <van-tab title="业绩流水" name="records">
          <van-pull-refresh v-model="refreshing" @refresh="onRefresh">
            <van-list v-model:loading="loading" :finished="finished" finished-text="没有更多了" @load="loadRecords">
              <div v-for="row in records" :key="row.id" class="row">
                <div class="row-top">
                  <span class="row-store">{{ row.storeName || '未命名门店' }}</span>
                  <span class="row-amount">{{ fen2yuan(row.amount) }}</span>
                </div>
                <div class="row-sub">
                  <span class="row-tag">{{ bizLabel(row.bizType) }}</span>
                  <span class="row-month">{{ row.month }}</span>
                </div>
                <div class="row-biz">{{ row.bizNo }}</div>
              </div>
              <van-empty v-if="!records.length && finished" description="当前筛选没有业绩记录" />
            </van-list>
          </van-pull-refresh>
        </van-tab>

        <van-tab title="月结奖金" name="bonuses">
          <van-pull-refresh v-model="refreshingBonus" @refresh="onRefreshBonus">
            <van-list v-model:loading="loadingBonus" :finished="finishedBonus" finished-text="没有更多了" @load="loadBonuses">
              <div v-for="row in bonuses" :key="row.id" class="row">
                <div class="row-top">
                  <span class="row-store">{{ row.storeName || '未命名门店' }}</span>
                  <span class="row-amount">{{ fen2yuan(row.bonusAmount) }}</span>
                </div>
                <div class="row-sub">
                  <span class="row-tag">{{ row.month }} · {{ ratio2percent(row.rate) }}%</span>
                  <span class="row-month">业绩 {{ fen2yuan(row.performance) }}</span>
                </div>
              </div>
              <van-empty v-if="!bonuses.length && finishedBonus" description="当前筛选没有月结记录，需先在电脑后台执行月结" />
            </van-list>
          </van-pull-refresh>
        </van-tab>
      </van-tabs>
    </div>

    <van-popup v-model:show="showMonth" position="bottom" round>
      <van-picker
        :columns="monthColumns"
        @confirm="onMonthConfirm"
        @cancel="showMonth = false"
      />
    </van-popup>
  </div>
</template>

<script setup>
import { computed, ref } from 'vue';
import { useRouter } from 'vue-router';
import { performanceApi } from '../api';
import { BIZ_TYPE } from '../utils/dict';
import { fen2yuan, ratio2percent } from '../utils/format';

const router = useRouter();

const tab = ref('records');
const month = ref('');
const showMonth = ref(false);

// 业绩流水
const records = ref([]);
const loading = ref(false);
const finished = ref(false);
const refreshing = ref(false);
let recordPage = 1;

// 月结奖金
const bonuses = ref([]);
const loadingBonus = ref(false);
const finishedBonus = ref(false);
const refreshingBonus = ref(false);
let bonusPage = 1;

const monthColumns = computed(() => {
  const list = [{ text: '全部月份', value: '' }];
  const now = new Date();
  for (let i = 0; i < 12; i += 1) {
    const d = new Date(now.getFullYear(), now.getMonth() - i, 1);
    const value = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`;
    list.push({ text: value, value });
  }
  return [list];
});

function bizLabel(type) {
  return BIZ_TYPE[type] || type;
}

function resetAll() {
  records.value = [];
  bonusPage = 1;
  bonuses.value = [];
  recordPage = 1;
  finished.value = false;
  finishedBonus.value = false;
  loadRecords();
  loadBonuses();
}

async function loadRecords() {
  loading.value = true;
  try {
    const data = await performanceApi.records({ page: recordPage, size: 20, month: month.value });
    records.value.push(...(data.records || []));
    finished.value = records.value.length >= (data.total || 0);
    recordPage += 1;
  } finally {
    loading.value = false;
  }
}

async function loadBonuses() {
  loadingBonus.value = true;
  try {
    const data = await performanceApi.bonuses({ page: bonusPage, size: 20, month: month.value });
    bonuses.value.push(...(data.records || []));
    finishedBonus.value = bonuses.value.length >= (data.total || 0);
    bonusPage += 1;
  } finally {
    loadingBonus.value = false;
  }
}

function onRefresh() {
  records.value = [];
  recordPage = 1;
  finished.value = false;
  refreshing.value = false;
  loadRecords();
}

function onRefreshBonus() {
  bonuses.value = [];
  bonusPage = 1;
  finishedBonus.value = false;
  refreshingBonus.value = false;
  loadBonuses();
}

function onMonthConfirm({ selectedOptions }) {
  month.value = (selectedOptions && selectedOptions[0] && selectedOptions[0].value) || '';
  showMonth.value = false;
  resetAll();
}
</script>

<style scoped>
.perf-page {
  min-height: 100vh;
  background: var(--page-bg, #f5f6f8);
  padding-bottom: env(safe-area-inset-bottom);
}

.body {
  padding-bottom: 20px;
}

.filter {
  margin: 10px 0 0;
}

.row {
  margin: 10px 12px 0;
  padding: 14px;
  background: #fff;
  border-radius: 10px;
}

.row-top {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 8px;
}

.row-store {
  flex: 1;
  min-width: 0;
  font-size: 15px;
  font-weight: 600;
  color: #1f2329;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.row-amount {
  flex: none;
  font-size: 16px;
  font-weight: 700;
  color: #326940;
  white-space: nowrap;
}

.row-sub {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  margin-top: 8px;
}

.row-tag {
  flex: none;
  padding: 1px 7px;
  border-radius: 4px;
  background: #edf4ea;
  font-size: 11px;
  color: #326940;
  white-space: nowrap;
}

.row-month {
  flex: none;
  font-size: 12px;
  color: #8a9099;
  white-space: nowrap;
}

.row-biz {
  margin-top: 6px;
  font-size: 11px;
  color: #b0b6bd;
  word-break: break-all;
}
</style>
