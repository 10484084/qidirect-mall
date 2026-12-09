<script setup>
import { onMounted, reactive, ref } from 'vue';
import { ElMessage, ElMessageBox } from 'element-plus';
import { levelApi, rechargeActivityApi } from '../../api';
import { fen2yuan, yuan2fen } from '../../utils/format';

const levels = ref([]);
const list = ref([]);
const loading = ref(false);
const dialogVisible = ref(false);
const editingId = ref(null);
const formRef = ref();
const form = reactive({
  title: '',
  timeRange: [],
  status: 0,
  tiers: []
});

async function load() {
  loading.value = true;
  try {
    list.value = (await rechargeActivityApi.list()) || [];
  } finally {
    loading.value = false;
  }
}

function openCreate() {
  editingId.value = null;
  form.title = '';
  form.timeRange = [];
  form.status = 0;
  form.tiers = levels.value.map((l) => ({ levelId: l.id, requiredYuan: fen2yuan(l.fee) }));
  dialogVisible.value = true;
}

function toPickerTime(value) {
  if (!value) return null;
  return String(value).replace('T', ' ').slice(0, 19);
}

function openEdit(row) {
  editingId.value = row.id;
  form.title = row.title;
  form.timeRange = row.startTime && row.endTime
    ? [toPickerTime(row.startTime), toPickerTime(row.endTime)]
    : [];
  form.status = row.status;
  form.tiers = (row.tiers || []).map((t) => ({
    levelId: t.levelId,
    requiredYuan: fen2yuan(t.requiredAmount || t.levelFee || 0)
  }));
  dialogVisible.value = true;
}

function addTier() {
  form.tiers.push({ levelId: null, requiredYuan: '' });
}

function removeTier(index) {
  form.tiers.splice(index, 1);
}

async function submit() {
  const valid = await formRef.value.validate().catch(() => false);
  if (!valid) return;
  if (!form.timeRange || form.timeRange.length !== 2) {
    ElMessage.warning('请选择活动时间段');
    return;
  }
  const payload = {
    title: form.title,
    startTime: form.timeRange[0],
    endTime: form.timeRange[1],
    status: form.status,
    tiers: form.tiers
      .filter((t) => t.levelId)
      .map((t) => ({
        levelId: t.levelId,
        requiredAmount: t.requiredYuan === '' || t.requiredYuan === null ? 0 : yuan2fen(t.requiredYuan)
      }))
  };
  if (!payload.tiers.length) {
    ElMessage.warning('请至少配置一个档位');
    return;
  }
  if (editingId.value) {
    await rechargeActivityApi.update(editingId.value, payload);
  } else {
    await rechargeActivityApi.create(payload);
  }  ElMessage.success('保存成功');
  dialogVisible.value = false;
  await load();
}

async function toggleStatus(row) {
  const enabled = row.status !== 1;
  try {
    await ElMessageBox.confirm(
      enabled ? '启用后，活动期内达到门槛的预存将计入活动余额并享买赠，确认启用？' : '停用后预存将计入常规余额、不享买赠，已有活动余额仍有效，确认停用？',
      '提示'
    );
  } catch {
    return;
  }
  await rechargeActivityApi.setStatus(row.id, enabled);
  ElMessage.success('状态已更新');
  await load();
}

function tierSummary(row) {
  return (row.tiers || [])
    .map((t) => `${t.levelName || t.levelId}${t.requiredAmount ? `满${fen2yuan(t.requiredAmount)}` : ''}`)
    .join('、');
}

onMounted(async () => {
  levels.value = (await levelApi.list()) || [];
  await load();
});
</script>

const PHASE_META = {
  RUNNING:  { text: '进行中', type: 'success' },
  PENDING:  { text: '未开始', type: 'warning' },
  EXPIRED:  { text: '已过期', type: 'info' },
  DISABLED: { text: '已停用', type: 'info' }
};

function phaseMeta(phase) {
  return PHASE_META[phase] || PHASE_META.DISABLED;
}

<template>
  <div class="page">
    <div class="page-header">
      <h2 class="page-title">订货会活动</h2>
      <el-button v-if="!list.length" type="primary" @click="openCreate">新建活动</el-button>
      <el-button v-else type="primary" @click="openEdit(list[0])">编辑活动</el-button>
    </div>

    <el-alert
      type="info"
      :closable="false"
      show-icon
      title="系统只有这一个订货会活动，需要调整就点「编辑活动」直接改。活动期内达到门槛的预存计入活动余额，活动余额只要有余即享买赠；活动外预存计入常规余额，不参与买赠。"
      class="mb16"
    />

    <el-table v-loading="loading" :data="list" border>
      <el-table-column prop="id" label="ID" width="70" />
      <el-table-column prop="title" label="活动名称" min-width="160" />
      <el-table-column label="活动时间" min-width="220">
        <template #default="{ row }">
          {{ row.startTime || '-' }} ~ {{ row.endTime || '-' }}
        </template>
      </el-table-column>
      <el-table-column label="档位门槛" min-width="220">
        <template #default="{ row }">{{ tierSummary(row) || '-' }}</template>
      </el-table-column>
      <el-table-column label="状态" width="110">
        <template #default="{ row }">
          <el-tag :type="phaseMeta(row.phase).type">{{ phaseMeta(row.phase).text }}</el-tag>
        </template>
      </el-table-column>
      <el-table-column prop="createdAt" label="创建时间" width="180" />
      <el-table-column label="操作" width="180" fixed="right">
        <template #default="{ row }">
          <el-button link type="primary" @click="openEdit(row)">编辑</el-button>
          <el-button link :type="row.status === 1 ? 'warning' : 'success'" @click="toggleStatus(row)">
            {{ row.status === 1 ? '停用' : '启用' }}
          </el-button>
        </template>
      </el-table-column>
    </el-table>

    <el-dialog v-model="dialogVisible" :title="editingId ? '编辑活动' : '新建活动'" width="760px">
      <el-form ref="formRef" :model="form" label-width="100px">
        <el-form-item label="活动名称" prop="title" :rules="[{ required: true, message: '请输入活动名称' }]">
          <el-input v-model="form.title" maxlength="64" style="width: 420px" />
        </el-form-item>
        <el-form-item label="活动时间" prop="timeRange" :rules="[{ required: true, message: '请选择活动时间段' }]">
          <el-date-picker
            v-model="form.timeRange"
            type="datetimerange"
            value-format="YYYY-MM-DD HH:mm:ss"
            start-placeholder="开始时间"
            end-placeholder="结束时间"
            style="width: 420px"
          />
        </el-form-item>
        <el-form-item label="状态">
          <el-switch v-model="form.status" :active-value="1" :inactive-value="0" active-text="启用" />
        </el-form-item>
        <el-form-item label="档位门槛">
          <div class="tier-list">
            <div v-for="(tier, index) in form.tiers" :key="index" class="tier-row">
              <el-select v-model="tier.levelId" placeholder="选择档位" style="width: 220px">
                <el-option v-for="l in levels" :key="l.id" :label="l.name" :value="l.id" />
              </el-select>
              <el-input v-model="tier.requiredYuan" placeholder="门槛金额（元），0=按档位费" style="width: 260px">
                <template #append>元</template>
              </el-input>
              <el-button link type="danger" @click="removeTier(index)">删除</el-button>
            </div>
            <el-button link type="primary" @click="addTier">+ 添加档位</el-button>
          </div>
        </el-form-item>
      </el-form>
      <template #footer>
        <el-button @click="dialogVisible = false">取消</el-button>
        <el-button type="primary" @click="submit">保存</el-button>
      </template>
    </el-dialog>
  </div>
</template>

<style scoped>
.page-header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-bottom: 16px;
}

.mb16 {
  margin-bottom: 16px;
}

.tier-list {
  width: 100%;
}

.tier-row {
  display: flex;
  gap: 8px;
  margin-bottom: 8px;
}
</style>
