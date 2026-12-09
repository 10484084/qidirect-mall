<script setup>
import { onMounted, reactive, ref } from 'vue';
import StoreSelect from '../../components/StoreSelect.vue';
import { financeApi } from '../../api';
import { fen2yuan } from '../../utils/format';

const list = ref([]);
const total = ref(0);
const loading = ref(false);
const query = reactive({
  storeId: null,
  bizType: '',
  page: 1,
  size: 20
});

const BIZ_TYPES = [
  { label: '活动预存入账', value: 'RECHARGE' },
  { label: '线下收款预存', value: 'OFFLINE' },
  { label: '订单活动余额抵扣', value: 'ORDER_BALANCE' },
  { label: '订单取消退回', value: 'ORDER_REFUND' },
  { label: '人工调整', value: 'ADJUST' }
];

async function load() {
  loading.value = true;
  try {
    const params = { balanceType: 1 };
    Object.entries(query).forEach(([k, v]) => {
      if (v !== '' && v !== null && v !== undefined) params[k] = v;
    });
    const result = await financeApi.walletLogs(params);
    list.value = result.records || [];
    total.value = result.total || 0;
  } finally {
    loading.value = false;
  }
}

function search() {
  query.page = 1;
  load();
}

function bizText(type) {
  return BIZ_TYPES.find((item) => item.value === type)?.label || type;
}

onMounted(load);
</script>

<template>
  <div class="page">
    <div class="page-header">
      <h2 class="page-title">活动余额明细</h2>
      <div class="page-desc">
        活动余额只要有余即享买赠；本页为只读明细，余额变动由预存、下单、订单取消等业务自动产生。
      </div>
    </div>

    <el-form inline class="filter">
      <el-form-item label="门店">
        <div style="width: 220px">
          <StoreSelect v-model="query.storeId" />
        </div>
      </el-form-item>
      <el-form-item label="业务类型">
        <el-select v-model="query.bizType" clearable placeholder="全部" style="width: 180px">
          <el-option v-for="item in BIZ_TYPES" :key="item.value" :label="item.label" :value="item.value" />
        </el-select>
      </el-form-item>
      <el-form-item>
        <el-button type="primary" @click="search">查询</el-button>
      </el-form-item>
    </el-form>

    <el-table v-loading="loading" :data="list" border>
      <el-table-column prop="storeName" label="门店" min-width="150" />
      <el-table-column label="业务类型" width="150">
        <template #default="{ row }">{{ bizText(row.bizType) }}</template>
      </el-table-column>
      <el-table-column label="变动" width="130">
        <template #default="{ row }">
          <span :class="row.direction === 1 ? 'in' : 'out'">
            {{ row.direction === 1 ? '+' : '-' }}¥{{ fen2yuan(row.amount) }}
          </span>
        </template>
      </el-table-column>
      <el-table-column label="变动后余额" width="130">
        <template #default="{ row }">¥{{ fen2yuan(row.balanceAfter) }}</template>
      </el-table-column>
      <el-table-column prop="bizNo" label="关联单号" width="200" />
      <el-table-column prop="remark" label="备注" min-width="180" />
      <el-table-column prop="createdAt" label="时间" width="180" />
    </el-table>

    <el-pagination
      v-model:current-page="query.page"
      v-model:page-size="query.size"
      :total="total"
      layout="total, prev, pager, next"
      class="pager"
      @current-change="load"
    />
  </div>
</template>

<style scoped>
.page-header {
  margin-bottom: 16px;
}

.page-desc {
  margin-top: 6px;
  font-size: 12px;
  color: #909aab;
}

.filter {
  margin-bottom: 12px;
}

.pager {
  margin-top: 16px;
}

.in {
  color: #d03050;
}

.out {
  color: #18a058;
}
</style>
