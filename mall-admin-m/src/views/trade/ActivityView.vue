<script setup>
import { computed, onMounted, reactive, ref } from 'vue';
import { showConfirmDialog, showSuccessToast, showToast } from 'vant';
import { rechargeActivityApi } from '../../api';
import { fen2yuan, yuan2fen } from '../../utils/format';


const activity = ref(null);
const loading = ref(false);
const showForm = ref(false);
const showStartPicker = ref(false);
const showEndPicker = ref(false);
const submitting = ref(false);
const editing = ref(false);

const form = reactive({
  title: '',
  startDate: '',
  endDate: '',
  startTimeText: '',
  endTimeText: '',
  minAmountYuan: ''
});

// 活动进行中不允许修改门槛
const thresholdLocked = computed(
  () => editing.value && activity.value && activity.value.phase === 'RUNNING'
);

const PHASE_META = {
  RUNNING: { text: '进行中', cls: 'running' },
  PENDING: { text: '未开始', cls: 'pending' },
  EXPIRED: { text: '已过期', cls: 'expired' },
  DISABLED: { text: '已停用', cls: 'disabled' }
};

const phase = computed(() => PHASE_META[activity.value?.phase] || PHASE_META.DISABLED);

const thresholdText = computed(() => {
  if (!activity.value) return '-';
  return activity.value.minAmount ? `满 ${fen2yuan(activity.value.minAmount)} 元` : '不设门槛';
});

// 起止时间分两行展示，避免长字符串折行；同时给出剩余天数提示
const timeInfo = computed(() => {
  const a = activity.value;
  if (!a || !a.startTime || !a.endTime) return null;
  const now = Date.now();
  const start = new Date(String(a.startTime).replace(' ', 'T')).getTime();
  const end = new Date(String(a.endTime).replace(' ', 'T')).getTime();
  let status = '';
  let statusCls = '';
  if (!Number.isNaN(start) && !Number.isNaN(end)) {
    const DAY = 86400000;
    if (now < start) {
      const days = Math.ceil((start - now) / DAY);
      status = days <= 1 ? '即将开始' : `${days} 天后开始`;
      statusCls = 'info';
    } else if (now > end) {
      status = '已结束';
      statusCls = 'muted';
    } else {
      const left = Math.ceil((end - now) / DAY);
      status = left <= 1 ? '今天结束' : `还剩 ${left} 天`;
      statusCls = left <= 3 ? 'warn' : 'normal';
    }
  }
  return {
    startDate: toDate(a.startTime),
    startTime: toTimePart(a.startTime),
    endDate: toDate(a.endTime),
    endTime: toTimePart(a.endTime),
    status,
    statusCls
  };
});

function toDate(value) {
  return value ? String(value).slice(0, 10) : '';
}

function toTimePart(value) {
  if (!value) return '00:00';
  const t = String(value).replace('T', ' ').slice(11, 16);
  return t || '00:00';
}

async function load() {
  loading.value = true;
  try {
    const list = (await rechargeActivityApi.list()) || [];
    activity.value = list.length ? list[0] : null;
  } finally {
    loading.value = false;
  }
}

function openCreate() {
  editing.value = false;
  form.title = '';
  form.startDate = '';
  form.endDate = '';
  form.startTimeText = '00:00';
  form.endTimeText = '23:59';
  form.minAmountYuan = '';
  showForm.value = true;
}

function openEdit() {
  const a = activity.value;
  if (!a) return;
  editing.value = true;
  form.title = a.title;
  form.startDate = toDate(a.startTime);
  form.endDate = toDate(a.endTime);
  form.startTimeText = toTimePart(a.startTime);
  form.endTimeText = toTimePart(a.endTime);
  form.minAmountYuan = a.minAmount ? fen2yuan(a.minAmount) : '';
  showForm.value = true;
}

async function submit() {
  if (!form.title.trim()) {
    showToast('请填写活动名称');
    return;
  }
  if (!form.startDate || !form.endDate) {
    showToast('请选择活动起止日期');
    return;
  }
  // 后端 LocalDateTime 只认 ISO-8601（T 分隔），不能用空格
  const startTime = `${form.startDate}T${form.startTimeText || '00:00'}:00`;
  const endTime = `${form.endDate}T${form.endTimeText || '23:59'}:00`;
  if (startTime >= endTime) {
    showToast('开始时间必须早于结束时间');
    return;
  }
  // 门槛锁定期间保持原值，避免禁用输入框取不到值
  const minAmount = thresholdLocked.value
    ? (activity.value?.minAmount || 0)
    : (form.minAmountYuan === '' || form.minAmountYuan === null ? 0 : yuan2fen(form.minAmountYuan));

  submitting.value = true;
  try {
    const payload = {
      title: form.title.trim(),
      startTime,
      endTime,
      status: editing.value ? (activity.value?.status ?? 0) : 0,
      minAmount
    };
    if (editing.value && activity.value) {
      await rechargeActivityApi.update(activity.value.id, payload);
    } else {
      await rechargeActivityApi.create(payload);
    }
    showSuccessToast('保存成功');
    showForm.value = false;
    await load();
  } catch (e) {
    // 错误已由请求层提示
  } finally {
    submitting.value = false;
  }
}

async function toggleStatus() {
  const a = activity.value;
  if (!a) return;
  const enabled = a.status !== 1;
  try {
    await showConfirmDialog({
      title: enabled ? '启用活动' : '停用活动',
      message: enabled
        ? '启用后，活动期内达到门槛的预存将计入活动余额并享买赠。'
        : '停用后预存将计入常规余额、不享买赠，已有活动余额仍有效。'
    });
  } catch {
    return;
  }
  await rechargeActivityApi.setStatus(a.id, enabled);
  showSuccessToast('状态已更新');
  await load();
}

onMounted(load);
</script>

<template>
  <div class="page">
    <div v-if="loading" class="loading">
      <van-loading size="24">加载中...</van-loading>
    </div>

    <template v-else>
      <!-- 无活动：引导新建 -->
      <div v-if="!activity" class="empty">
        <van-empty image="search" description="还没有订货会活动" />
        <div class="empty-tip">
          系统只支持一个订货会活动。开启后，活动期内达到门槛的预存将计入活动余额并享买赠。
        </div>
        <van-button type="primary" block round @click="openCreate">新建活动</van-button>
      </div>

      <!-- 已有活动 -->
      <template v-else>
        <div class="card">
          <div class="card-head">
            <div class="title">{{ activity.title }}</div>
            <span class="badge" :class="phase.cls">{{ phase.text }}</span>
          </div>
          <div class="row row-time">
            <span class="label">活动时间</span>
            <div class="time-block">
              <div class="time-line">
                <span class="time-date">{{ timeInfo ? timeInfo.startDate : '-' }}</span>
                <span class="time-clock">{{ timeInfo ? timeInfo.startTime : '' }}</span>
                <span class="time-flag">起</span>
              </div>
              <div class="time-line">
                <span class="time-date">{{ timeInfo ? timeInfo.endDate : '-' }}</span>
                <span class="time-clock">{{ timeInfo ? timeInfo.endTime : '' }}</span>
                <span class="time-flag">止</span>
              </div>
              <div v-if="timeInfo && timeInfo.status" class="time-status" :class="timeInfo.statusCls">
                {{ timeInfo.status }}
              </div>
            </div>
          </div>
          <div class="row">
            <span class="label">活动门槛</span>
            <span class="value">{{ thresholdText }}</span>
          </div>
          <div class="tip">
            活动期内预存金额达到门槛才计入活动余额（享买赠），低于门槛计入常规余额。活动进行中不可修改门槛。
          </div>
        </div>

        <div class="actions">
          <van-button type="primary" block round @click="openEdit">编辑活动</van-button>
          <van-button
            :type="activity.status === 1 ? 'warning' : 'success'"
            block
            round
            plain
            class="mt12"
            @click="toggleStatus"
          >
            {{ activity.status === 1 ? '停用活动' : '启用活动' }}
          </van-button>
        </div>
      </template>
    </template>

    <!-- 新建 / 编辑弹层 -->
    <van-popup v-model:show="showForm" position="bottom" round :style="{ maxHeight: '88%' }">
      <div class="form-wrap">
        <div class="form-title">{{ editing ? '编辑活动' : '新建活动' }}</div>
        <van-form @submit="submit">
          <van-cell-group inset>
            <van-field
              v-model="form.title"
              label="活动名称"
              placeholder="如：2027 春季订货会"
              required
            />
            <van-field
              v-model="form.startDate"
              label="开始日期"
              placeholder="请选择"
              readonly
              is-link
              required
              @click="showStartPicker = true"
            />
            <van-field v-model="form.startTimeText" label="开始时间" placeholder="HH:mm" />
            <van-field
              v-model="form.endDate"
              label="结束日期"
              placeholder="请选择"
              readonly
              is-link
              required
              @click="showEndPicker = true"
            />
            <van-field v-model="form.endTimeText" label="结束时间" placeholder="HH:mm" />
            <van-field
              v-model="form.minAmountYuan"
              type="number"
              label="活动门槛"
              placeholder="留空或 0 表示不设门槛"
              :disabled="thresholdLocked"
            >
              <template #extra><span class="unit">元</span></template>
            </van-field>
          </van-cell-group>

          <div v-if="thresholdLocked" class="lock-tip">
            活动进行中不允许修改门槛。如需调整请先停用活动。
          </div>

          <div class="form-actions">
            <van-button block round @click="showForm = false">取消</van-button>
            <van-button type="primary" block round native-type="submit" :loading="submitting" class="mt12">
              保存
            </van-button>
          </div>
        </van-form>
      </div>

    </van-popup>

    <!-- 日期选择弹层：与表单弹层平级，避免 Vant 弹层嵌套导致不显示 -->
    <van-popup v-model:show="showStartPicker" position="bottom" round :z-index="3000" teleport="body">
      <van-date-picker
        :model-value="form.startDate ? form.startDate.split('-') : []"
        title="选择开始日期"
        @confirm="({ selectedValues }) => { form.startDate = selectedValues.join('-'); showStartPicker = false; }"
        @cancel="showStartPicker = false"
      />
    </van-popup>

    <van-popup v-model:show="showEndPicker" position="bottom" round :z-index="3000" teleport="body">
      <van-date-picker
        :model-value="form.endDate ? form.endDate.split('-') : []"
        title="选择结束日期"
        @confirm="({ selectedValues }) => { form.endDate = selectedValues.join('-'); showEndPicker = false; }"
        @cancel="showEndPicker = false"
      />
    </van-popup>
  </div>
</template>

<style scoped>
.page {
  min-height: 100vh;
  background: #f5f6f8;
  padding-bottom: 24px;
  /* 无导航栏，顶部留出状态栏/刘海安全区 */
  padding-top: env(safe-area-inset-top, 8px);
}

.loading {
  padding: 60px 0;
  display: flex;
  justify-content: center;
}

.empty {
  padding: 20px 16px;
}

.empty-tip {
  font-size: 13px;
  line-height: 1.7;
  color: #8a9099;
  margin: -8px 0 20px;
  text-align: center;
}

.card {
  margin: 12px 12px 0;
  background: #fff;
  border-radius: 10px;
  padding: 16px;
}

.card-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-bottom: 14px;
}

.title {
  font-size: 17px;
  font-weight: 600;
  color: #1f2329;
  flex: 1;
  margin-right: 8px;
}

.badge {
  font-size: 12px;
  padding: 2px 8px;
  border-radius: 10px;
  white-space: nowrap;
}

.badge.running {
  color: #326940;
  background: #e8f5ec;
}

.badge.pending {
  color: #b8860b;
  background: #fdf5e6;
}

.badge.expired,
.badge.disabled {
  color: #8a9099;
  background: #f2f3f5;
}

.row {
  display: flex;
  align-items: flex-start;
  font-size: 14px;
  padding: 7px 0;
}

/* 左侧标签固定宽度，保证「活动时间」「活动门槛」两行左右对齐 */
.label {
  flex: 0 0 auto;
  width: 64px;
  color: #8a9099;
  line-height: 1.5;
}

.value {
  flex: 1;
  color: #1f2329;
  font-weight: 500;
  text-align: right;
}

.time-block {
  text-align: right;
  flex: 1;
  min-width: 0;
}

.time-line {
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 8px;
  line-height: 1.6;
}

/* 日期与时间统一字号、字重，避免同一行出现粗细不一致 */
.time-date,
.time-clock {
  font-size: 14px;
  font-weight: 500;
  color: #1f2329;
  font-variant-numeric: tabular-nums;
}

.time-clock {
  color: #4b5159;
}

/* 起 / 止 固定宽度，保证两行右边缘对齐 */
.time-flag {
  flex: 0 0 auto;
  width: 16px;
  height: 16px;
  font-size: 10px;
  line-height: 16px;
  text-align: center;
  color: #8a9099;
  background: #f2f3f5;
  border-radius: 3px;
}

.time-status {
  margin-top: 4px;
  font-size: 12px;
}

.time-status.normal {
  color: #326940;
}

.time-status.warn {
  color: #e6a23c;
}

.time-status.info {
  color: #4b8bf5;
}

.time-status.muted {
  color: #8a9099;
}

.tip {
  margin-top: 10px;
  padding-top: 10px;
  border-top: 1px dashed #ebedf0;
  font-size: 12px;
  line-height: 1.7;
  color: #8a9099;
}

.actions {
  padding: 16px 12px 0;
}

.mt12 {
  margin-top: 12px;
}

.form-wrap {
  padding: 20px 0 24px;
}

.form-title {
  font-size: 16px;
  font-weight: 600;
  text-align: center;
  margin-bottom: 18px;
  color: #1f2329;
}

.unit {
  color: #8a9099;
}

.lock-tip {
  margin: 10px 16px 0;
  font-size: 12px;
  line-height: 1.6;
  color: #e6a23c;
}

.form-actions {
  padding: 20px 16px 0;
}
</style>
