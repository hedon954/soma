import { ProtocolError } from "./domain.js";
import type { AgentEvent } from "./domain.js";
import { userQuestionsParameters, validateQuestionActions } from "./user-questions.js";

export interface DeviceToolDefinition {
  name: string;
  description?: string;
  schemaVersion: 1 | 2 | 3 | 4 | 5;
  mutation: boolean;
  appDirectOnly?: true;
  parameters: {
    type: "object";
    properties: Record<string, Record<string, unknown>>;
    required?: string[];
    additionalProperties: false;
  };
}

export function effectiveAllowedDeviceTools(
  initial: string[],
  _events?: AgentEvent[],
): string[] {
  return [...new Set(initial)];
}

const stringValue = { type: "string" };
const numberValue = { type: "number" };
const integerValue = { type: "integer" };
const booleanValue = { type: "boolean" };
const setEntries = {
  type: "array",
  items: {
    type: "object",
    properties: {
      reps: integerValue,
      external_weight_kg: numberValue,
    },
    additionalProperties: false,
  },
};
const targetKindValue = { type: "string", enum: ["repetitions", "duration"] };
const lateralityValue = { type: "string", enum: ["none", "alternating", "both", "left", "right"] };
const muscleIDValue = {
  type: "string",
  enum: [
    "trapezius", "upper-back", "lower-back", "chest", "biceps", "triceps",
    "forearm", "back-deltoids", "front-deltoids", "abs", "obliques", "adductor",
    "abductors", "hamstring", "quadriceps", "calves", "gluteal", "neck",
  ],
};
const exerciseMuscleFields = {
  primary_muscle_ids: { type: "array", items: muscleIDValue, minItems: 1 },
  secondary_muscle_ids: { type: "array", items: muscleIDValue },
};
const effortSideValue = { type: "string", enum: ["none", "left", "right"] };
const setEntriesV4 = {
  type: "array",
  minItems: 1,
  maxItems: 200,
  items: {
    type: "object",
    properties: {
      logical_set_index: { type: "integer", minimum: 1, maximum: 1_000 },
      side: effortSideValue,
      target_kind: targetKindValue,
      reps: { type: "integer", minimum: 1, maximum: 1_000 },
      duration_seconds: { type: "integer", minimum: 1, maximum: 86_400 },
      external_weight_kg: { type: "number", minimum: 0, maximum: 1_000 },
      rest_seconds: { type: "integer", minimum: 0, maximum: 3_600 },
    },
    required: ["logical_set_index", "side", "target_kind"],
    additionalProperties: false,
  },
};
const templateExercisesV2 = {
  type: "array",
  items: {
    type: "object",
    properties: {
      exercise_id: integerValue,
      order: integerValue,
      target_sets: integerValue,
      target_reps: integerValue,
      target_weight_kg: numberValue,
      target_rest_seconds: integerValue,
      first_set_is_warmup: booleanValue,
      equipment_kind: stringValue,
      notes: stringValue,
    },
    required: ["exercise_id", "order"],
    additionalProperties: false,
  },
};
const templateSetPrescriptionsV3 = {
  type: "array",
  items: {
    type: "object",
    properties: {
      order: { type: "integer", minimum: 1, maximum: 100 },
      kind: { type: "string", enum: ["warmup", "working"] },
      target_kind: { type: "string", enum: ["repetitions", "duration"] },
      target_reps: { type: "integer", minimum: 1, maximum: 1_000 },
      target_duration_seconds: { type: "integer", minimum: 1, maximum: 86_400 },
      target_weight_kg: { type: "number", minimum: 0, maximum: 1_000 },
      left_weight_kg: { type: "number", minimum: 0, maximum: 1_000 },
      right_weight_kg: { type: "number", minimum: 0, maximum: 1_000 },
      notes: stringValue,
    },
    required: ["order", "kind", "target_kind"],
    additionalProperties: false,
  },
};
const templateExercisesV3 = {
  type: "array",
  items: {
    type: "object",
    properties: {
      exercise_id: { type: "integer", minimum: 1 },
      order: { type: "integer", minimum: 1, maximum: 100 },
      laterality: { type: "string", enum: ["none", "alternating", "both", "left", "right"] },
      target_rest_seconds: { type: "integer", minimum: 0, maximum: 3_600 },
      rest_between_sides_seconds: { type: "integer", minimum: 0, maximum: 3_600 },
      equipment_kind: stringValue,
      notes: stringValue,
      set_prescriptions: templateSetPrescriptionsV3,
    },
    required: ["exercise_id", "order", "laterality", "set_prescriptions"],
    additionalProperties: false,
  },
};
const mealItems = {
  type: "array",
  items: {
    type: "object",
    properties: {
      id: stringValue,
      name: stringValue,
      portion_description: stringValue,
      calories: integerValue,
      protein: numberValue,
      carbs: numberValue,
      fat: numberValue,
      total_sugar: numberValue,
      food_profile_id: integerValue,
      amount: numberValue,
      unit: stringValue,
    },
    required: ["name"],
    additionalProperties: false,
  },
};
function parameters(
  properties: Record<string, Record<string, unknown>>,
  required: string[] = [],
): DeviceToolDefinition["parameters"] {
  return {
    type: "object",
    properties,
    ...(required.length === 0 ? {} : { required }),
    additionalProperties: false,
  };
}

function recordDomainDefinitions(): DeviceToolDefinition[] {
  const listParameters = parameters({
    date_from: stringValue,
    date_to: stringValue,
    sort: stringValue,
    limit: integerValue,
    cursor: stringValue,
  });
  const listWorkoutsParameters = parameters({
    exercise_id: integerValue,
    muscle_group: stringValue,
    date_from: stringValue,
    date_to: stringValue,
    sort: stringValue,
    limit: integerValue,
    cursor: stringValue,
  });
  const listMealsParameters = parameters({
    date_from: stringValue,
    date_to: stringValue,
    meal_type: { type: "string", enum: ["早餐", "午餐", "下午点心", "晚餐", "加餐"] },
    query: stringValue,
    include_items: booleanValue,
    sort: stringValue,
    limit: integerValue,
    cursor: stringValue,
  });
  const recordIDParameters = parameters(
    { record_id: integerValue },
    ["record_id"],
  );
  const workoutProperties = {
    exercise_id: integerValue,
    occurred_at: stringValue,
    set_entries: setEntries,
    rest_seconds: integerValue,
    duration_minutes: integerValue,
    form_score: integerValue,
    intensity: stringValue,
    feedback: stringValue,
  };
  const mealProperties = {
    record_id: integerValue,
    occurred_at: stringValue,
    meal_type: stringValue,
    title: stringValue,
    calories: integerValue,
    protein: numberValue,
    carbs: numberValue,
    fat: numberValue,
    total_sugar: numberValue,
    glycemic_speed: { type: "string", enum: ["slow", "moderate", "fast"] },
    glycemic_assessment: stringValue,
    items: mealItems,
    note: stringValue,
  };
  const bodyProperties = {
    record_id: integerValue,
    occurred_at: stringValue,
    weight: numberValue,
    body_fat: numberValue,
    waist: numberValue,
    posture_note: stringValue,
    safety_note: stringValue,
  };
  return [
    { name: "list_workouts", schemaVersion: 2, mutation: false, parameters: listWorkoutsParameters },
    { name: "get_workout", schemaVersion: 2, mutation: false, parameters: recordIDParameters },
    {
      name: "get_training_summary",
      schemaVersion: 1,
      mutation: false,
      parameters: parameters({
        date_from: stringValue,
        date_to: stringValue,
      }),
    },
    {
      name: "create_workout",
      schemaVersion: 2,
      mutation: true,
      parameters: parameters(workoutProperties, ["exercise_id"]),
    },
    {
      name: "delete_workout",
      schemaVersion: 2,
      mutation: true,
      parameters: recordIDParameters,
    },
    { name: "list_meals", schemaVersion: 2, mutation: false, parameters: listMealsParameters },
    { name: "get_meal", schemaVersion: 2, mutation: false, parameters: recordIDParameters },
    {
      name: "create_meal",
      schemaVersion: 2,
      mutation: true,
      parameters: parameters(
        Object.fromEntries(Object.entries(mealProperties).filter(([key]) => key !== "record_id")),
        ["title"],
      ),
    },
    { name: "delete_meal", schemaVersion: 2, mutation: true, parameters: recordIDParameters },
    {
      name: "search_food_profiles",
      schemaVersion: 1,
      mutation: false,
      parameters: parameters(
        {
          query: stringValue,
          limit: { type: "integer", minimum: 1, maximum: 20 },
        },
        ["query"],
      ),
    },
    {
      name: "propose_food_profile",
      schemaVersion: 1,
      mutation: false,
      parameters: parameters(
        {
          canonical_name: stringValue,
          variant_spec: stringValue,
          aliases: { type: "array", items: stringValue },
          reference_amount: numberValue,
          reference_unit: { type: "string", enum: ["g", "mL", "serving"] },
          serving_grams: numberValue,
          calories: integerValue,
          kilojoules: numberValue,
          protein: numberValue,
          carbs: numberValue,
          fat: numberValue,
          barcode: stringValue,
          source_turn_id: stringValue,
          source_image_index: { type: "integer", minimum: 1, maximum: 20 },
          note: stringValue,
        },
        ["canonical_name", "reference_amount", "reference_unit"],
      ),
    },
    {
      name: "update_food_profile",
      schemaVersion: 1,
      mutation: true,
      parameters: parameters(
        {
          food_profile_id: integerValue,
          canonical_name: stringValue,
          variant_spec: stringValue,
          aliases: { type: "array", items: stringValue },
          reference_amount: numberValue,
          reference_unit: { type: "string", enum: ["g", "mL", "serving"] },
          serving_grams: numberValue,
          calories: integerValue,
          kilojoules: numberValue,
          protein: numberValue,
          carbs: numberValue,
          fat: numberValue,
          barcode: stringValue,
          source_turn_id: stringValue,
          source_image_index: { type: "integer", minimum: 1, maximum: 20 },
          note: stringValue,
        },
        ["food_profile_id"],
      ),
    },
    {
      name: "list_body_entries",
      schemaVersion: 2,
      mutation: false,
      parameters: listParameters,
    },
    {
      name: "get_body_entry",
      schemaVersion: 2,
      mutation: false,
      parameters: recordIDParameters,
    },
    {
      name: "create_body_entry",
      schemaVersion: 2,
      mutation: true,
      parameters: parameters(
        Object.fromEntries(Object.entries(bodyProperties).filter(([key]) => key !== "record_id")),
      ),
    },
    {
      name: "delete_body_entry",
      schemaVersion: 2,
      mutation: true,
      parameters: recordIDParameters,
    },
  ];
}

const definitions: DeviceToolDefinition[] = [
  {
    name: "get_daily_energy",
    schemaVersion: 1,
    mutation: false,
    appDirectOnly: true,
    parameters: parameters({}),
  },
  {
    name: "read_session_media",
    schemaVersion: 1,
    mutation: false,
    appDirectOnly: true,
    parameters: parameters(
      {
        turn_id: stringValue,
        image_indices: { type: "array", items: integerValue },
      },
      ["turn_id"],
    ),
  },
  {
    name: "record_energy_context",
    description: "只记录用户明确的生活事实和日期范围内的完整性，不向模型返回健康依据或消耗系数。",
    schemaVersion: 1,
    mutation: true,
    parameters: parameters({
      date_from: stringValue,
      date_to: stringValue,
      energy_context: {
        type: "object",
        properties: {
          work_posture: { type: "string", enum: ["sitting", "standing", "walking"] },
          work_hours: numberValue,
          work_days_per_week: integerValue,
          commuting_description: stringValue,
          commuting_walk_minutes: numberValue,
          housework_description: stringValue,
          housework_minutes: numberValue,
          food_complete: booleanValue,
          training_complete: booleanValue,
          walking_coverage_complete: booleanValue,
          fluid_change_concern: booleanValue,
        },
        additionalProperties: false,
      },
    }, ["energy_context"]),
  },
  {
    name: "ask_user_questions",
    schemaVersion: 1,
    mutation: false,
    parameters: userQuestionsParameters,
  },
  {
    name: "propose_training_schedule",
    description: "校验一份训练计划草稿并交给用户确认。不写入计划。",
    schemaVersion: 1,
    mutation: false,
    parameters: parameters({
      name: stringValue,
      anchor_date: stringValue,
      slots: {
        type: "array",
        items: {
          type: "object",
          properties: {
            kind: { type: "string", enum: ["rest", "training"] },
            contents: { type: "array", items: {
              type: "object", properties: {
                kind: { type: "string", enum: ["exercise", "course", "plan"] },
                program_id: integerValue,
                schedule_id: integerValue,
                exercises: templateExercisesV3,
              }, required: ["kind"], additionalProperties: false,
            } },
          },
          required: ["kind"],
          additionalProperties: false,
        },
      },
    }, ["name", "slots"]),
  },
  {
    name: "search_exercises",
    schemaVersion: 2,
    mutation: false,
    parameters: parameters({ query: stringValue, limit: integerValue }, ["query"]),
  },
  {
    name: "create_exercise",
    schemaVersion: 2,
    mutation: true,
    parameters: parameters({ exercise_name: stringValue }, ["exercise_name"]),
  },
  {
    name: "create_exercise",
    schemaVersion: 3,
    mutation: true,
    parameters: parameters(
      {
        exercise_names: {
          type: "array",
          items: stringValue,
          minItems: 1,
          maxItems: 20,
        },
      },
      ["exercise_names"],
    ),
  },
  {
    name: "update_exercise",
    schemaVersion: 2,
    mutation: true,
    parameters: parameters(
      { exercise_id: integerValue, exercise_name: stringValue },
      ["exercise_id", "exercise_name"],
    ),
  },
  {
    name: "search_exercises",
    schemaVersion: 4,
    mutation: false,
    parameters: parameters(
      {
        query: stringValue,
        target_kind: targetKindValue,
        laterality: lateralityValue,
        limit: { type: "integer", minimum: 1, maximum: 20 },
      },
      ["query"],
    ),
  },
  {
    name: "create_exercise",
    schemaVersion: 4,
    mutation: true,
    parameters: parameters(
      {
        exercises: {
          type: "array",
          minItems: 1,
          maxItems: 20,
          items: {
            type: "object",
            properties: {
              exercise_name: stringValue,
              target_kind: targetKindValue,
              laterality: lateralityValue,
            },
            required: ["exercise_name", "target_kind", "laterality"],
            additionalProperties: false,
          },
        },
      },
      ["exercises"],
    ),
  },
  {
    name: "update_exercise",
    schemaVersion: 4,
    mutation: true,
    parameters: parameters(
      {
        exercise_id: { type: "integer", minimum: 1 },
        exercise_name: stringValue,
        target_kind: targetKindValue,
        laterality: lateralityValue,
      },
      ["exercise_id"],
    ),
  },
  {
    name: "create_exercise",
    schemaVersion: 5,
    mutation: true,
    parameters: parameters({
      exercises: {
        type: "array",
        minItems: 1,
        maxItems: 20,
        items: {
          type: "object",
          properties: {
            exercise_name: stringValue,
            target_kind: targetKindValue,
            laterality: lateralityValue,
            ...exerciseMuscleFields,
          },
          required: ["exercise_name", "target_kind", "laterality", "primary_muscle_ids", "secondary_muscle_ids"],
          additionalProperties: false,
        },
      },
    }, ["exercises"]),
  },
  {
    name: "archive_exercise",
    schemaVersion: 2,
    mutation: true,
    parameters: parameters({ exercise_id: integerValue }, ["exercise_id"]),
  },
  {
    name: "merge_exercises",
    schemaVersion: 2,
    mutation: true,
    parameters: parameters(
      { exercise_id: integerValue, target_exercise_id: integerValue },
      ["exercise_id", "target_exercise_id"],
    ),
  },
  ...recordDomainDefinitions(),
  {
    name: "create_workout",
    schemaVersion: 3,
    mutation: true,
    parameters: parameters(
      {
        workouts: {
          type: "array",
          minItems: 1,
          maxItems: 20,
          items: {
            type: "object",
            properties: {
              exercise_id: integerValue,
              occurred_at: stringValue,
              set_entries: setEntries,
              rest_seconds: integerValue,
              duration_minutes: integerValue,
              form_score: integerValue,
              intensity: stringValue,
              feedback: stringValue,
            },
            required: ["exercise_id"],
            additionalProperties: false,
          },
        },
      },
      ["workouts"],
    ),
  },
  {
    name: "create_workout",
    schemaVersion: 4,
    mutation: true,
    parameters: parameters(
      {
        day_type: stringValue,
        workouts: {
          type: "array",
          minItems: 1,
          maxItems: 20,
          items: {
            type: "object",
            properties: {
              exercise_id: { type: "integer", minimum: 1 },
              target_kind: targetKindValue,
              laterality: lateralityValue,
              occurred_at: stringValue,
              set_entries: setEntriesV4,
              rest_seconds: { type: "integer", minimum: 0, maximum: 3_600 },
              duration_minutes: { type: "integer", minimum: 0, maximum: 1_440 },
              calories: integerValue,
        calories_scope: { type: "string", enum: ["active", "gross", "unknown"] },
              form_score: { type: "integer", minimum: 0, maximum: 100 },
              intensity: stringValue,
              feedback: stringValue,
            },
            required: ["exercise_id", "target_kind", "laterality", "set_entries"],
            additionalProperties: false,
          },
        },
      },
      ["workouts"],
    ),
  },
  {
    name: "list_programs",
    schemaVersion: 2,
    mutation: false,
    parameters: parameters({}),
  },
  {
    name: "get_program",
    schemaVersion: 2,
    mutation: false,
    parameters: parameters({ program_id: integerValue }, ["program_id"]),
  },
  {
    name: "create_program",
    schemaVersion: 2,
    mutation: true,
    parameters: parameters(
      {
        program_name: stringValue,
        goal: stringValue,
        schedule_hint: stringValue,
        template_exercises: templateExercisesV2,
      },
      ["program_name", "template_exercises"],
    ),
  },
  {
    name: "update_program",
    schemaVersion: 2,
    mutation: true,
    parameters: parameters(
      {
        program_id: integerValue,
        program_name: stringValue,
        schedule_hint: stringValue,
        template_exercises: templateExercisesV2,
      },
      ["program_id", "template_exercises"],
    ),
  },
  {
    name: "get_program",
    schemaVersion: 3,
    mutation: false,
    parameters: parameters(
      { program_id: { type: "integer", minimum: 1 } },
      ["program_id"],
    ),
  },
  {
    name: "create_program",
    schemaVersion: 3,
    mutation: true,
    parameters: parameters(
      {
        program_name: stringValue,
        overview: stringValue,
        schedule_hint: stringValue,
        template_exercises: templateExercisesV3,
      },
      ["program_name", "template_exercises"],
    ),
  },
  {
    name: "update_program",
    schemaVersion: 3,
    mutation: true,
    parameters: parameters(
      {
        program_id: { type: "integer", minimum: 1 },
        program_name: stringValue,
        schedule_hint: stringValue,
        template_exercises: templateExercisesV3,
      },
      ["program_id", "template_exercises"],
    ),
  },
  {
    name: "archive_program",
    schemaVersion: 2,
    mutation: true,
    parameters: parameters({ program_id: integerValue }, ["program_id"]),
  },
  {
    name: "delete_program",
    schemaVersion: 2,
    mutation: true,
    parameters: parameters({ program_id: integerValue }, ["program_id"]),
  },
  {
    name: "start_program",
    schemaVersion: 2,
    mutation: true,
    parameters: parameters(
      { program_id: integerValue, auto_recording_policy: stringValue },
      ["program_id"],
    ),
  },
  {
    name: "load_skill",
    schemaVersion: 2,
    mutation: false,
    parameters: parameters({ skill_id: stringValue }, ["skill_id"]),
  },
  {
    name: "update_workout",
    schemaVersion: 2,
    mutation: true,
    parameters: parameters(
      {
        record_id: integerValue,
        occurred_at: stringValue,
        exercise_id: integerValue,
        set_entries: setEntries,
        rest_seconds: integerValue,
        duration_minutes: integerValue,
        form_score: integerValue,
        intensity: stringValue,
        feedback: stringValue,
      },
      ["record_id"],
    ),
  },
  {
    name: "update_workout",
    schemaVersion: 4,
    mutation: true,
    parameters: parameters(
      {
        record_id: { type: "integer", minimum: 1 },
        occurred_at: stringValue,
        exercise_id: { type: "integer", minimum: 1 },
        target_kind: targetKindValue,
        laterality: lateralityValue,
        set_entries: setEntriesV4,
        rest_seconds: { type: "integer", minimum: 0, maximum: 3_600 },
        duration_minutes: { type: "integer", minimum: 0, maximum: 1_440 },
        calories: integerValue,
        calories_scope: { type: "string", enum: ["active", "gross", "unknown"] },
        form_score: { type: "integer", minimum: 0, maximum: 100 },
        intensity: stringValue,
        feedback: stringValue,
      },
      ["record_id", "target_kind", "laterality"],
    ),
  },
  {
    name: "update_meal",
    schemaVersion: 2,
    mutation: true,
    parameters: parameters(
      {
        record_id: integerValue,
        occurred_at: stringValue,
        meal_type: stringValue,
        title: stringValue,
        calories: integerValue,
        protein: numberValue,
        carbs: numberValue,
        fat: numberValue,
        total_sugar: numberValue,
        glycemic_speed: { type: "string", enum: ["slow", "moderate", "fast"] },
        glycemic_assessment: stringValue,
        items: mealItems,
        note: stringValue,
      },
      ["record_id"],
    ),
  },
  {
    name: "update_body",
    schemaVersion: 2,
    mutation: true,
    parameters: parameters(
      {
        record_id: integerValue,
        occurred_at: stringValue,
        weight: numberValue,
        body_fat: numberValue,
        waist: numberValue,
        posture_note: stringValue,
        safety_note: stringValue,
      },
      ["record_id"],
    ),
  },
  {
    name: "update_gym",
    schemaVersion: 2,
    mutation: true,
    parameters: parameters({
      gym_name: stringValue,
      summary: stringValue,
      media_source: stringValue,
      equipment: {
        type: "array",
        items: {
          type: "object",
          properties: {
            name: stringValue,
            category: stringValue,
            capabilities: stringValue,
            confidence: numberValue,
          },
          required: ["name", "category", "capabilities"],
          additionalProperties: false,
        },
      },
    }),
  },
  {
    name: "switch_gym",
    schemaVersion: 2,
    mutation: true,
    parameters: parameters({ gym_name: stringValue }, ["gym_name"]),
  },
  {
    name: "record_performance_analysis",
    schemaVersion: 2,
    mutation: true,
    parameters: parameters(
      {
        performance_id: integerValue,
        input_fingerprint: stringValue,
        evidence: stringValue,
        limitations: stringValue,
        feedback: stringValue,
      },
      [
        "performance_id",
        "input_fingerprint",
        "evidence",
        "limitations",
        "feedback",
      ],
    ),
  },
  {
    name: "submit_feedback",
    description:
      "只有用户当前消息明确要求向 Soma 维护者提交产品反馈时调用；设备发送当前消息原文和当前附件，不用于训练或身体反馈。",
    schemaVersion: 2,
    mutation: true,
    parameters: parameters({}),
  },
  {
    name: "merge_meals", schemaVersion: 1, mutation: true,
    parameters: parameters({
      target_record_id: integerValue,
      source_record_ids: { type: "array", items: integerValue, minItems: 1, maxItems: 10 },
      title: stringValue,
      meal_type: { type: "string", enum: ["早餐", "午餐", "下午点心", "晚餐", "加餐"] },
      occurred_at: stringValue,
    }, ["target_record_id", "source_record_ids"]),
  },
  { name: "get_memories", schemaVersion: 1, mutation: false, parameters: parameters({ memory_ids: { type: "array", items: integerValue, maxItems: 5 }, query: stringValue, include_evidence: booleanValue, cursor: stringValue }) },
  { name: "save_memory", schemaVersion: 1, mutation: true, parameters: parameters({ memory_id: integerValue, topic: stringValue, when_to_use: stringValue, conclusion: stringValue, user_quote: stringValue, previous_understanding: stringValue, corrected_result: stringValue, record_type: { type: "string", enum: ["workout", "meal", "body", "exercise"] }, record_id: integerValue }, ["conclusion", "user_quote", "corrected_result"]) },
  { name: "delete_memory", schemaVersion: 1, mutation: true, parameters: parameters({ memory_id: integerValue }, ["memory_id"]) },
  { name: "show_daily_meals", schemaVersion: 1, mutation: false, parameters: parameters({ date: stringValue }) },
  { name: "list_training_days", schemaVersion: 1, mutation: false, parameters: parameters({ day_type: stringValue, tag: stringValue, include_sets: booleanValue, nature: { type: "string", enum: ["regular", "deload"] }, date_from: stringValue, date_to: stringValue, limit: integerValue, cursor: stringValue }) },
  { name: "show_training_day", schemaVersion: 1, mutation: false, parameters: parameters({ day_type: stringValue, date: stringValue }) },
  { name: "save_training_arrangement", schemaVersion: 1, mutation: true, parameters: parameters({ arrangement_id: integerValue, day_type: stringValue, content: stringValue, date_from: stringValue, date_to: stringValue, nature: { type: "string", enum: ["regular", "deload"] }, cancel: booleanValue }) },
  { name: "web_search", schemaVersion: 1, mutation: false, appDirectOnly: true, parameters: parameters({ query: stringValue }, ["query"]) },
];

const mediaTools = new Set([
  "create_workout", "update_workout", "create_meal", "update_meal", "create_body_entry", "update_body", "update_gym",
]);
for (const definition of definitions) {
  if (mediaTools.has(definition.name)) {
    definition.parameters = {
      ...definition.parameters,
      properties: { ...definition.parameters.properties, attach_original_media: booleanValue },
    };
  }
}

const remoteDefinitions = definitions.filter((definition) => !definition.appDirectOnly);

export const deviceToolRegistry = new Map(
  remoteDefinitions.map((definition) => [definition.name, definition]),
);
export const deviceToolRegistryByVersion = new Map(
  remoteDefinitions.map((definition) => [
    registryKey(definition.name, definition.schemaVersion),
    definition,
  ]),
);

export function validateDeviceTool(input: {
  name: string;
  schemaVersion: number;
  arguments: Record<string, unknown>;
  allowedNames: string[];
  parameters?: DeviceToolDefinition["parameters"];
}): DeviceToolDefinition {
  const definition = deviceToolRegistryByVersion.get(
    registryKey(input.name, input.schemaVersion),
  ) ?? (input.schemaVersion === 1
    ? deviceToolRegistry.get(input.name)
    : undefined);
  if (
    definition === undefined ||
    !input.allowedNames.includes(input.name)
  ) {
    throw new ProtocolError(
      "tool_schema_unsupported",
      "设备不支持该 Tool Schema。",
      409,
    );
  }
  validateSchema(input.arguments, definition.parameters, input.name);
  if (input.name === "ask_user_questions") {
    validateQuestionActions(input.arguments, (name, args) => {
      const target = deviceToolRegistry.get(name);
      if (target === undefined) invalidSchema("按钮绑定的工具不存在。");
      validateDeviceTool({ name, schemaVersion: target.schemaVersion, arguments: args, allowedNames: input.allowedNames });
    });
  }
  if (input.parameters !== undefined) {
    validateSchema(input.arguments, input.parameters, input.name);
  }
  if (input.schemaVersion === 3 && [
    "get_program", "create_program", "update_program",
  ].includes(input.name)) validatePlanV3(input);
  if (input.schemaVersion >= 4) validateToolV4(input);
  if (input.schemaVersion === 5) validateExerciseMusclesV5(input);
  rejectForbiddenValues(input.arguments);
  return definition;
}

function validateExerciseMusclesV5(input: { name: string; arguments: Record<string, unknown> }): void {
  function validateSelection(fields: Record<string, unknown>): void {
    const primary = fields.primary_muscle_ids;
    const secondary = fields.secondary_muscle_ids;
    if (!Array.isArray(primary) || primary.length === 0 || !Array.isArray(secondary) ||
        new Set([...primary, ...secondary]).size !== primary.length + secondary.length) {
      invalidSchema("须提供主要和辅助受力块 ID，主要至少一项，全部 ID 不重复。");
    }
  }
  if (input.name === "create_exercise" && Array.isArray(input.arguments.exercises)) {
    for (const exercise of input.arguments.exercises) validateSelection(exercise as Record<string, unknown>);
  }
}

function validateToolV4(input: {
  name: string;
  arguments: Record<string, unknown>;
}): void {
  if (input.name === "create_exercise") {
    const exercises = input.arguments.exercises;
    if (!Array.isArray(exercises)) return;
    exercises.forEach((item, index) => {
      if (!isObject(item) || typeof item.exercise_name !== "string" || item.exercise_name.trim() === "") {
        invalidSchema(`create_exercise.exercises[${index}].exercise_name 不能为空。`);
      }
    });
    return;
  }
  if (input.name === "update_exercise") {
    if (input.arguments.exercise_name === undefined &&
        input.arguments.target_kind === undefined &&
        input.arguments.laterality === undefined) {
      invalidSchema("update_exercise 至少需要一个更新字段。");
    }
    return;
  }
  if (input.name === "create_workout") {
    const workouts = input.arguments.workouts;
    if (!Array.isArray(workouts)) return;
    workouts.forEach((workout, index) => {
      if (!isObject(workout)) invalidSchema(`create_workout.workouts[${index}] 无效。`);
      validateWorkoutV4(workout as Record<string, unknown>, `create_workout.workouts[${index}]`);
    });
    return;
  }
  if (input.name === "update_workout" && input.arguments.set_entries !== undefined) {
    validateWorkoutV4(input.arguments, "update_workout");
  }
}

function validateWorkoutV4(
  workout: Record<string, unknown>,
  path: string,
): void {
  const targetKind = workout.target_kind;
  const laterality = workout.laterality;
  if (targetKind !== "repetitions" && targetKind !== "duration") {
    invalidSchema(`${path}.target_kind 无效。`);
  }
  if (typeof laterality !== "string" || !["none", "alternating", "both", "left", "right"].includes(laterality)) {
    invalidSchema(`${path}.laterality 无效。`);
  }
  const entries = workout.set_entries;
  if (!Array.isArray(entries) || entries.length < 1 || entries.length > 200) {
    invalidSchema(`${path}.set_entries 必须包含 1 到 200 条 effort。`);
  }
  const sidesBySet = new Map<number, string[]>();
  for (const [index, raw] of entries.entries()) {
    if (!isObject(raw)) invalidSchema(`${path}.set_entries[${index}] 无效。`);
    const entry = raw as Record<string, unknown>;
    const entryPath = `${path}.set_entries[${index}]`;
    const logicalIndex = requireInteger(
      entry.logical_set_index,
      1,
      1_000,
      `${entryPath}.logical_set_index`,
    );
    const side = entry.side;
    if (typeof side !== "string" || !["none", "left", "right"].includes(side)) {
      invalidSchema(`${entryPath}.side 无效。`);
    }
    if (entry.target_kind !== targetKind) {
      invalidSchema(`${entryPath}.target_kind 必须与训练一致。`);
    }
    if (targetKind === "repetitions") {
      requireInteger(entry.reps, 1, 1_000, `${entryPath}.reps`);
      if (entry.duration_seconds !== undefined) {
        invalidSchema(`${entryPath} 次数和时长不能同时提供。`);
      }
    } else {
      requireInteger(entry.duration_seconds, 1, 86_400, `${entryPath}.duration_seconds`);
      if (entry.reps !== undefined) {
        invalidSchema(`${entryPath} 时长和次数不能同时提供。`);
      }
    }
    const sides = sidesBySet.get(logicalIndex) ?? [];
    sides.push(side as string);
    sidesBySet.set(logicalIndex, sides);
  }
  for (const [logicalIndex, sides] of sidesBySet) {
    const unique = new Set(sides);
    const valid = laterality === "none"
      ? unique.size === 1 && unique.has("none") && sides.length === 1
      : laterality === "left"
        ? unique.size === 1 && unique.has("left") && sides.length === 1
        : laterality === "right"
          ? unique.size === 1 && unique.has("right") && sides.length === 1
          : unique.size === 2 && unique.has("left") && unique.has("right") && sides.length === 2;
    if (!valid) {
      invalidSchema(`${path}.set_entries logical_set_index=${logicalIndex} 与 laterality 冲突。`);
    }
  }
}

export function normalizeToolArguments(
  value: Record<string, unknown>,
  schema: Record<string, unknown>,
): Record<string, unknown> {
  return normalizeSchemaValue(value, schema) as Record<string, unknown>;
}

function normalizeSchemaValue(
  value: unknown,
  schema: Record<string, unknown>,
): unknown {
  const type = schema.type;
  const expected = typeof type === "string"
    ? [type]
    : Array.isArray(type) && type.every((item) => typeof item === "string")
      ? type as string[]
      : [];
  if (typeof value === "string") {
    if (expected.includes("integer")) {
      return parsedNumericString(value, true) ?? value;
    }
    if (expected.includes("number")) {
      return parsedNumericString(value, false) ?? value;
    }
  }
  if (isObject(value) && expected.includes("object")) {
    const properties = isObject(schema.properties) ? schema.properties : {};
    return Object.fromEntries(Object.entries(value).map(([key, item]) => {
      const child = properties[key];
      return [
        key,
        isObject(child) ? normalizeSchemaValue(item, child) : item,
      ];
    }));
  }
  if (Array.isArray(value) && expected.includes("array") && isObject(schema.items)) {
    return value.map((item) => normalizeSchemaValue(
      item,
      schema.items as Record<string, unknown>,
    ));
  }
  return value;
}

function parsedNumericString(value: string, requiresInteger: boolean): number | undefined {
  const compact = value.trim();
  if (compact.length === 0) return undefined;
  const decimal = String.raw`\+?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?`;
  let parsed: number;
  if (new RegExp(`^${decimal}$`).test(compact)) {
    parsed = Number(compact);
  } else {
    const match = compact.match(new RegExp(`^(${decimal})\\s*\/\\s*(${decimal})$`));
    if (match === null) return undefined;
    const denominator = Number(match[2]);
    if (denominator === 0) return undefined;
    parsed = Number(match[1]) / denominator;
  }
  if (!Number.isFinite(parsed) || parsed < 0) return undefined;
  if (requiresInteger && !Number.isInteger(parsed)) return undefined;
  return parsed;
}

function registryKey(name: string, schemaVersion: number): string {
  return `${name}@${schemaVersion}`;
}

function validateSchema(
  value: unknown,
  schema: Record<string, unknown>,
  path: string,
): void {
  const type = schema.type;
  const expected = typeof type === "string"
    ? [type]
    : Array.isArray(type) && type.every((item) => typeof item === "string")
      ? type as string[]
      : [];
  if (expected.length > 0 && !expected.some((item) => matchesType(value, item))) {
    invalidSchema(`${path} 类型无效。`);
  }
  const allowed = schema.enum;
  if (Array.isArray(allowed) && !allowed.includes(value)) {
    invalidSchema(`${path} 枚举值无效。`);
  }
  if (typeof value === "number") {
    if (!Number.isFinite(value)) invalidSchema(`${path} 数值无效。`);
    if (typeof schema.minimum === "number" && value < schema.minimum) {
      invalidSchema(`${path} 小于允许范围。`);
    }
    if (typeof schema.maximum === "number" && value > schema.maximum) {
      invalidSchema(`${path} 超出允许范围。`);
    }
  }
  if (isObject(value) && expected.includes("object")) {
    const properties = isObject(schema.properties) ? schema.properties : {};
    const required = Array.isArray(schema.required)
      ? schema.required.filter((item): item is string => typeof item === "string")
      : [];
    const missing = required.find((key) => value[key] === undefined);
    if (missing !== undefined) invalidSchema(`${path}.${missing} 缺少必填字段。`);
    if (schema.additionalProperties === false) {
      const unknown = Object.keys(value).find((key) => properties[key] === undefined);
      if (unknown !== undefined) invalidSchema(`${path}.${unknown} 是未声明字段。`);
    }
    for (const [key, item] of Object.entries(value)) {
      const child = properties[key];
      if (isObject(child)) validateSchema(item, child, `${path}.${key}`);
    }
  }
  if (Array.isArray(value) && expected.includes("array")) {
    if (typeof schema.minItems === "number" && value.length < schema.minItems) {
      invalidSchema(`${path} 少于允许条数。`);
    }
    if (typeof schema.maxItems === "number" && value.length > schema.maxItems) {
      invalidSchema(`${path} 超过允许条数。`);
    }
    if (isObject(schema.items)) {
      value.forEach((item, index) =>
        validateSchema(item, schema.items as Record<string, unknown>, `${path}[${index}]`));
    }
  }
}

function matchesType(value: unknown, type: string): boolean {
  switch (type) {
    case "object": return isObject(value);
    case "array": return Array.isArray(value);
    case "string": return typeof value === "string";
    case "boolean": return typeof value === "boolean";
    case "integer": return typeof value === "number" && Number.isInteger(value);
    case "number": return typeof value === "number";
    case "null": return value === null;
    default: return false;
  }
}

function validatePlanV3(input: {
  name: string;
  arguments: Record<string, unknown>;
}): void {
  if (input.name === "get_program") {
    requireInteger(input.arguments.program_id, 1, Number.MAX_SAFE_INTEGER, "get_program.program_id");
    return;
  }
  if (input.name === "update_program") {
    requireInteger(
      input.arguments.program_id,
      1,
      Number.MAX_SAFE_INTEGER,
      "update_program.program_id",
    );
  }
  const exercises = input.arguments.template_exercises;
  if (!Array.isArray(exercises) || exercises.length < 1 || exercises.length > 100) {
    invalidSchema(`${input.name}.template_exercises 必须包含 1 到 100 个动作。`);
  }
  const exerciseOrders = new Set<number>();
  for (const [exerciseIndex, rawExercise] of exercises.entries()) {
    if (!isObject(rawExercise)) invalidSchema(`${input.name}.template_exercises[${exerciseIndex}] 无效。`);
    const exercise = rawExercise as Record<string, unknown>;
    const path = `${input.name}.template_exercises[${exerciseIndex}]`;
    requireInteger(exercise.exercise_id, 1, Number.MAX_SAFE_INTEGER, `${path}.exercise_id`);
    const order = requireInteger(exercise.order, 1, 100, `${path}.order`);
    if (exerciseOrders.has(order)) invalidSchema(`${path}.order 不能重复。`);
    exerciseOrders.add(order);
    const laterality = exercise.laterality;
    if (typeof laterality !== "string" || !["none", "alternating", "both", "left", "right"].includes(laterality)) {
      invalidSchema(`${path}.laterality 无效。`);
    }
    if (exercise.target_rest_seconds !== undefined) {
      requireInteger(exercise.target_rest_seconds, 0, 3_600, `${path}.target_rest_seconds`);
    }
    if (exercise.rest_between_sides_seconds !== undefined) {
      requireInteger(
        exercise.rest_between_sides_seconds,
        0,
        3_600,
        `${path}.rest_between_sides_seconds`,
      );
      if (laterality !== "both") {
        invalidSchema(`${path}.rest_between_sides_seconds 只适用于 both。`);
      }
    }
    const sets = exercise.set_prescriptions;
    if (!Array.isArray(sets) || sets.length < 1 || sets.length > 100) {
      invalidSchema(`${path}.set_prescriptions 必须包含 1 到 100 个组。`);
    }
    const setOrders = new Set<number>();
    for (const [setIndex, rawSet] of sets.entries()) {
      if (!isObject(rawSet)) invalidSchema(`${path}.set_prescriptions[${setIndex}] 无效。`);
      const set = rawSet as Record<string, unknown>;
      const setPath = `${path}.set_prescriptions[${setIndex}]`;
      const setOrder = requireInteger(set.order, 1, 100, `${setPath}.order`);
      if (setOrders.has(setOrder)) invalidSchema(`${setPath}.order 不能重复。`);
      setOrders.add(setOrder);
      if (set.target_kind === "repetitions") {
        requireInteger(set.target_reps, 1, 1_000, `${setPath}.target_reps`);
        if (set.target_duration_seconds !== undefined) {
          invalidSchema(`${setPath} 的次数和时长不能同时有效。`);
        }
      } else if (set.target_kind === "duration") {
        requireInteger(
          set.target_duration_seconds,
          1,
          86_400,
          `${setPath}.target_duration_seconds`,
        );
        if (set.target_reps !== undefined) {
          invalidSchema(`${setPath} 的次数和时长不能同时有效。`);
        }
      } else {
        invalidSchema(`${setPath}.target_kind 无效。`);
      }
      for (const key of ["target_weight_kg", "left_weight_kg", "right_weight_kg"]) {
        if (set[key] !== undefined) requireNumber(set[key], 0, 1_000, `${setPath}.${key}`);
      }
      if (laterality === "none" &&
          (set.left_weight_kg !== undefined || set.right_weight_kg !== undefined)) {
        invalidSchema(`${setPath} 的 none 不能设置逐侧重量。`);
      }
      if (laterality === "left" && set.right_weight_kg !== undefined) {
        invalidSchema(`${setPath} 的 left 不能设置右侧重量。`);
      }
      if (laterality === "right" && set.left_weight_kg !== undefined) {
        invalidSchema(`${setPath} 的 right 不能设置左侧重量。`);
      }
    }
  }
}

function requireInteger(
  value: unknown,
  minimum: number,
  maximum: number,
  path: string,
): number {
  if (typeof value !== "number" || !Number.isInteger(value) ||
      value < minimum || value > maximum) invalidSchema(`${path} 整数超出允许范围。`);
  return value as number;
}

function requireNumber(
  value: unknown,
  minimum: number,
  maximum: number,
  path: string,
): void {
  if (typeof value !== "number" || !Number.isFinite(value) ||
      value < minimum || value > maximum) invalidSchema(`${path} 数值超出允许范围。`);
}

function isObject(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function invalidSchema(message: string): never {
  throw new ProtocolError(
    "tool_schema_unsupported",
    `Tool 参数不符合固定 Schema：${message}`,
    409,
  );
}

function rejectForbiddenValues(
  value: Record<string, unknown> | unknown[],
): void {
  for (const [key, item] of Object.entries(value)) {
    const normalized = key.toLowerCase();
    if (
      normalized.includes("api_key") ||
      normalized.includes("authorization") ||
      normalized.includes("file_path") ||
      normalized.includes("local_path") ||
      normalized.includes("url")
    ) {
      throw new ProtocolError(
        "invalid_request",
        "Tool 参数包含不允许的设备路径、URL 或密钥字段。",
        400,
      );
    }
    if (item !== null && typeof item === "object") {
      rejectForbiddenValues(
        item as Record<string, unknown> | unknown[],
      );
    }
  }
}
