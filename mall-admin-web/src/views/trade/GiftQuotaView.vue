<script setup>
import { computed, onMounted, reactive, ref } from 'vue';
import { ElMessage, ElMessageBox } from 'element-plus';
import StoreSelect from '../../components/StoreSelect.vue';
import { giftQuotaApi, levelApi, rechargeActivityApi } from '../../api';
import { fen2yuan } from '../../utils/format';
import { useUserStore } from '../../stores/user';

const userStore = useUserStore();
const canVoid = computed(() => userStore.hasPerm('finance:abnormal'));

const levels = ref([]);
const activities = ref([]);
const list = ref([]);
const total = ref(0);
const loading = ref(false);
const query = reactive({
  storeId: null,
  activityId: null,
  levelId: null,
  status: null,
  page: 1,
  size: 20
});

const logsVisible = ref(false);
const logs = ref([]);
const currentQuota = ref(null);

async function load() {
  loading.value = true;
  try {
    const params = {};
    Object.entries(query).forEach(([k, v]) => {
      if (v !== '' && v !== null && v !== undefined) params[k] = v;
    });
    const result = await giftQuotaApi.page(params);
    list.value = result.records || [];
    total.value = result.total || 0;
  } finally {
    loading.value = false;
  }
}

async function openLogs(row) {
  currentQuota.value = row;
  logs.value = (await giftQuotaApi.logs(row.id)) || [];
  logsVisible.value = true;
}

async function voidQuota(row) {
  let value;
  try {
    const result = await ElMessageBox.prompt('作废后未使用额度将清零，已使用部分不追溯。请输入作废原因：', '作废额度', {
      inputPlaceholder: '作废原因'
    });
    value = result.value;
  } catch {
    return;
  }
  await giftQuotaApi.voidQuota(row.id, value || '后台作废');
  ElMessage.success('已作废');
  await load();
}

function typeText(type) {
  return { GRANT: '发放', USE: '核销', RESTORE: '退回', VOID: '作废' }[type] || type;
}

onMounted(async () => {
  levels.value = (await levelApi.list()) || [];
  activities.value = (await rechargeActivityApi.list()) || [];
  await load();
});
</script>

<template>
  <div class="page">
    <div class="page-header">
      <h2 class="page-title">买赠额度</h2>
    </div>

    <el-form inline class="filter">
      <el-form-item label="门店">
        <div style="width: 220px">
          <StoreSelect v-model="query.storeId" />
        </div>
      </el-form-item>
      <el-form-item label="活动">
        <el-select v-model="query.activityId" clearable placeholder="全部" style="width: 180px">
          <el-option v-for="a in activities" :key="a.id" :label="a.title" :value="a.id" />
        </el-select>
      </el-form-item>
      <el-form-item label="档位">
        <el-select v-model="query.levelId" clearable placeholder="全部" style="width: 150px">
          <el-option v-for="l in levels" :key="l.id" :label="l.name" :value="l.id" />
        </el-select>
      </el-form-item>
      <el-form-item label="状态">
        <el-select v-model="query.status" clearable placeholder="全部" style="width: 120px">
          <el-option label="有效" :value="1" />
          <el-option label="作废" :value="2" />
        </el-select>
      </el-form-item>
      <el-form-item>
        <el-button type="primary" @click="query.page = 1; load()">查询</el-button>
      </el-form-item>
    </el-form>

    <el-table v-loading="loading" :data="list" border>
      <el-table-column prop="id" label="ID" width="70" />
      <el-table-column prop="storeName" label="门店" min-width="140" />
      <el-table-column prop="activityTitle" label="活动" min-width="140" />
      <el-table-column prop="levelName" label="档位" width="110" />
      <el-table-column prop="sourceNo" label="来源预存单" width="190" />
      <el-table-column label="总额" width="110">
        <template #default="{ row }">¥{{ fen2yuan(row.totalAmount) }}</template>
      </el-table-column>
      <el-table-column label="已核销" width="110">
        <template #default="{ row }">¥{{ fen2yuan(row.usedAmount) }}</template>
      </el-table-column>
      <el-table-column label="剩余" width="110">
        <template #default="{ row }">¥{{ fen2yuan(row.remainingAmount) }}</template>
      </el-table-column>
      <el-table-column label="状态" width="90">
        <template #default="{ row }">
          <el-tag :type="row.status === 1 ? 'success' : 'info'">{{ row.status === 1 ? '有效' : '作废' }}</el-tag>
        </template>
      </el-table-column>
      <el-table-column prop="createdAt" label="获得时间" width="180" />
      <el-table-column label="操作" width="160" fixed="right">
        <template #default="{ row }">
          <el-button link type="primary" @click="openLogs(row)">流水</el-button>
          <el-button v-if="row.status === 1 && canVoid" link type="danger" @click="voidQuota(row)">作废</el-button>
        </template>
      </el-table-column>
    </el-table>

    <el-pagination
      v-model:current-page="query.page"
      v-model:page-size="query.size"
      :total="total"
      layout="total, prev, pager, next"
      class="pager"
      @current-change="load"
    />

    <el-dialog v-model="logsVisible" :title="`额度流水 - ${currentQuota?.sourceNo || ''}`" width="820px">
      <el-table :data="logs" border>
        <el-table-column label="类型" width="100">
          <template #default="{ row }">{{ typeText(row.type) }}</template>
        </el-table-column>
        <el-table-column prop="orderNo" label="关联单号" width="190" />
        <el-table-column label="金额" width="110">
          <template #default="{ row }">¥{{ fen2yuan(row.amount) }}</template>
        </el-table-column>
        <el-table-column label="操作后剩余" width="130">
          <template #default="{ row }">¥{{ fen2yuan(row.balanceAfter) }}</template>
        </el-table-column>
        <el-table-column prop="remark" label="备注" min-width="160" />
        <el-table-column prop="createdAt" label="时间" width="180" />
      </el-table>
    </el-dialog>
  </div>
</template>

<style scoped>
.page-header {
  margin-bottom: 16px;
}

.filter {
  margin-bottom: 12px;
}

.pager {
  margin-top: 16px;
}
</style>
