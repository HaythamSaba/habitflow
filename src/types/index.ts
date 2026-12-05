// ============================================
// DATABASE TYPES (matching Supabase schema)
// ============================================

export interface Habit {
  id: string
  user_id: string
  name: string
  description: string | null
  icon: string
  color: string
  frequency: 'daily' | 'weekly' | 'custom'
  frequency_days: number[] | null
  target_count: number
  archived: boolean
  position: number
  created_at: string
  updated_at: string
  checked: boolean
  category_id: string | null;
}

export interface Completion {
  id: string
  habit_id: string
  user_id: string
  completed_at: string
  notes: string | null
  mood_rating: number | null
  created_at: string
}

export interface Achievement {
  id: string
  user_id: string
  type: string
  habit_id: string | null
  unlocked_at: string
  metadata: Record<string, unknown> | null
  emoji: string
  name: string
  description: string
  points_reward: number
  rarity: string
}

// Category type
export interface Category {
  id: string;
  user_id: string;
  name: string;
  color: string;
  icon: string;
  created_at: string;
}

export interface HabitTemplate {
  id: string;
  name: string;
  description: string;
  icon: string;
  color: string;
  frequency: 'daily' | 'weekly' | 'custom';
  target_count: number;
  category_name: string;
  tags: string[];
}
