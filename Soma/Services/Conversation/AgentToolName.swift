import Foundation

enum AgentToolName: String, Codable, CaseIterable, Equatable, Sendable {
    case searchExercises = "search_exercises"
    case createExercise = "create_exercise"
    case updateExercise = "update_exercise"
    case archiveExercise = "archive_exercise"
    case mergeExercises = "merge_exercises"
    case listWorkouts = "list_workouts"
    case getWorkout = "get_workout"
    case getTrainingSummary = "get_training_summary"
    case createWorkout = "create_workout"
    case deleteWorkout = "delete_workout"
    case listMeals = "list_meals"
    case getMeal = "get_meal"
    case createMeal = "create_meal"
    case deleteMeal = "delete_meal"
    case searchFoodProfiles = "search_food_profiles"
    case proposeFoodProfile = "propose_food_profile"
    case updateFoodProfile = "update_food_profile"
    case listBodyEntries = "list_body_entries"
    case getBodyEntry = "get_body_entry"
    case createBodyEntry = "create_body_entry"
    case deleteBodyEntry = "delete_body_entry"
    case listPrograms = "list_programs"
    case getProgram = "get_program"
    case createProgram = "create_program"
    case updateProgram = "update_program"
    case archiveProgram = "archive_program"
    case deleteProgram = "delete_program"
    case startProgram = "start_program"
    case proposeTrainingSchedule = "propose_training_schedule"
    case loadSkill = "load_skill"
    case readSessionMedia = "read_session_media"
    case askUserQuestions = "ask_user_questions"
    case updateWorkout = "update_workout"
    case updateMeal = "update_meal"
    case updateBody = "update_body"
    case updateGym = "update_gym"
    case switchGym = "switch_gym"
    case recordPerformanceAnalysis = "record_performance_analysis"
    case submitFeedback = "submit_feedback"
    case recordEnergyContext = "record_energy_context"
    case getDailyEnergy = "get_daily_energy"
    case webSearch = "web_search"
    case saveTrainingArrangement = "save_training_arrangement"
    case showTrainingDay = "show_training_day"
    case listTrainingDays = "list_training_days"
    case showDailyMeals = "show_daily_meals"
    case deleteMemory = "delete_memory"
    case saveMemory = "save_memory"
    case getMemories = "get_memories"
    case mergeMeals = "merge_meals"

    var isTypedTool: Bool {
        switch self {
        case .searchExercises, .createExercise, .updateExercise,
             .archiveExercise, .mergeExercises, .listWorkouts,
             .getWorkout, .getTrainingSummary, .createWorkout, .deleteWorkout, .listMeals,
             .updateWorkout, .getMeal, .createMeal, .updateMeal, .deleteMeal,
             .searchFoodProfiles, .proposeFoodProfile, .updateFoodProfile, .listBodyEntries,
             .getBodyEntry, .createBodyEntry, .deleteBodyEntry,
             .updateBody,
             .listPrograms, .getProgram, .createProgram,
             .updateProgram, .archiveProgram, .deleteProgram,
             .mergeMeals,
             .startProgram,
             .getMemories,
             .saveMemory,
             .deleteMemory,
             .showDailyMeals,
             .listTrainingDays,
             .showTrainingDay,
             .saveTrainingArrangement:
            true
        default:
            false
        }
    }

    var isMutation: Bool {
        switch self {
        case .searchExercises,
             .listWorkouts,
             .getWorkout,
             .getTrainingSummary,
             .listMeals,
             .getMeal,
             .getDailyEnergy,
             .searchFoodProfiles,
             .proposeFoodProfile,
             .listBodyEntries,
             .getBodyEntry,
             .listPrograms,
             .getProgram,
             .loadSkill, .readSessionMedia, .askUserQuestions, .proposeTrainingSchedule,
             .getMemories,
             .showDailyMeals,
             .listTrainingDays,
             .showTrainingDay,
             .webSearch:
            false
        default:
            true
        }
    }

    var schemaVersion: Int {
        switch self {
        case .askUserQuestions, .proposeTrainingSchedule, .recordEnergyContext,
             .getDailyEnergy, .readSessionMedia, .getTrainingSummary,
             .searchFoodProfiles, .mergeMeals,
             .proposeFoodProfile, .updateFoodProfile,
             .getMemories,
             .saveMemory,
             .deleteMemory,
             .showDailyMeals,
             .listTrainingDays,
             .showTrainingDay,
             .saveTrainingArrangement,
             .webSearch:
            1
        case .createExercise:
            5
        case .searchExercises, .updateExercise, .createWorkout,
             .updateWorkout:
            4
        case .getProgram,
             .createProgram,
             .updateProgram:
            3
        case .archiveExercise,
             .mergeExercises,
             .listWorkouts,
             .getWorkout,
             .deleteWorkout,
             .listMeals,
             .getMeal,
             .createMeal,
             .deleteMeal,
             .listBodyEntries,
             .getBodyEntry,
             .createBodyEntry,
             .deleteBodyEntry,
             .listPrograms,
             .archiveProgram,
             .deleteProgram,
             .startProgram,
             .loadSkill,
             .updateMeal,
             .updateBody,
             .updateGym,
             .switchGym,
             .recordPerformanceAnalysis,
             .submitFeedback:
            2
        }
    }

    /// 新调用只广告当前版本；升级前持久化的远程 Job 仍可按原版本交回设备执行。
    var supportedSchemaVersions: Set<Int> {
        switch self {
        case .createExercise:
            [1, 2, 3, 4, 5]
        case .searchExercises, .updateExercise:
            [1, 2, 4]
        case .createWorkout:
            [1, 2, 3, 4]
        case .updateWorkout:
            [1, 2, 4]
        case .getProgram, .createProgram, .updateProgram:
            [1, 2, 3]
        default:
            [1, schemaVersion]
        }
    }

    var displayTitle: String {
        switch self {
        case .searchExercises: "搜索动作"
        case .createExercise: "创建动作"
        case .updateExercise: "更新动作"
        case .archiveExercise: "归档动作"
        case .mergeExercises: "合并动作"
        case .listWorkouts: "读取训练列表"
        case .getWorkout: "读取训练详情"
        case .getTrainingSummary: "读取周期训练汇总"
        case .createWorkout: "创建训练记录"
        case .deleteWorkout: "删除训练记录"
        case .listMeals: "读取饮食列表"
        case .getMeal: "读取饮食详情"
        case .createMeal: "创建饮食记录"
        case .deleteMeal: "删除饮食记录"
        case .searchFoodProfiles: "搜索常吃标品"
        case .proposeFoodProfile: "推荐常吃标品"
        case .updateFoodProfile: "更新常吃标品"
        case .listBodyEntries: "读取身体记录列表"
        case .getBodyEntry: "读取身体记录详情"
        case .createBodyEntry: "创建身体记录"
        case .deleteBodyEntry: "删除身体记录"
        case .listPrograms: "读取课程列表"
        case .getProgram: "读取课程详情"
        case .createProgram: "创建训练课程"
        case .updateProgram: "更新训练课程"
        case .archiveProgram: "归档训练课程"
        case .deleteProgram: "删除训练课程"
        case .startProgram: "开始课程带练"
        case .loadSkill: "加载 Skill"
        case .readSessionMedia: "读取历史图片"
        case .askUserQuestions: "等待你的回答"
        case .proposeTrainingSchedule: "起草训练计划"
        case .updateWorkout: "更新训练"
        case .updateMeal: "更新饮食"
        case .updateBody: "更新身体信息"
        case .updateGym: "更新健身房"
        case .switchGym: "切换健身房"
        case .recordPerformanceAnalysis: "保存视频复盘"
        case .submitFeedback: "提交产品反馈"
        case .recordEnergyContext: "记录生活与完整性事实"
        case .getDailyEnergy: "读取今日饮食与能量"
        case .webSearch: "联网搜索"
        case .saveTrainingArrangement: "保存训练安排"
        case .showTrainingDay: "展示训练对照"
        case .listTrainingDays: "读取训练日索引"
        case .showDailyMeals: "展示全天饮食"
        case .deleteMemory: "删除教练记忆"
        case .saveMemory: "保存教练记忆"
        case .getMemories: "读取教练记忆"
        case .mergeMeals: "合并饮食记录"
        }
    }

    var isAppDirectOnly: Bool {
        self == .getDailyEnergy || self == .readSessionMedia || self == .webSearch
    }
}
