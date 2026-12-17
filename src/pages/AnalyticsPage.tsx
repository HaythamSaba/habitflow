import { useHabits } from "@/hooks/useHabits";
import { useAnalytics } from "@/hooks/useAnalytics";
import { BarChart3, TrendingUp, Target, Flame } from "lucide-react";
import { CompletionTrendChart } from "@/components/analytics/CompletionTrendChart";
import { HabitPerformanceChart } from "@/components/analytics/HabitPerformanceChart";
import { ActivityHeatmap } from "@/components/analytics/ActivityHeatmap";
import { StatCard } from "@/components/ui/StatCard";
import PageHeader from "@/components/ui/PageHeader";
import { ChartCard } from "@/components/ui/ChartCard";
export function AnalyticsPage() {
  const { habits } = useHabits();

  const {
    totalCompletions,
    averageRate,
    bestStreak,
    lineChartData,
    barChartData,
  } = useAnalytics();

  const totalHabits = habits.filter((h) => !h.archived).length || 0;

  return (
    <div className="space-y-4 md:space-y-6 lg:space-y-8 overflow-x-hidden p-4 sm:p-6">
      <PageHeader
        title="Analytics"
        description="Your progress over the last 30 days"
      />

      <div className="grid grid-cols-2 lg:grid-cols-4 gap-2 sm:gap-3 md:gap-4 lg:gap-6">
        <StatCard
          value={totalHabits}
          title="Active Habits"
          description="Currently tracking"
          icon={<BarChart3 className="w-4 h-4 lg:w-6 lg:h-6" />}
          tone="primary"
        />

        <StatCard
          value={totalCompletions}
          title="Completions"
          description="Last 30 days"
          icon={<TrendingUp className="w-4 h-4 lg:w-6 lg:h-6" />}
          tone="secondary"
        />

        <StatCard
          value={averageRate}
          isPercentage={true}
          title="Avg Rate"
          description="Daily targets met, last 30 days"
          icon={<Target className="w-4 h-4 lg:w-6 lg:h-6" />}
          tone="blue"
        />

        <StatCard
          value={bestStreak}
          title="Longest Streak"
          description="Best habit, all time"
          icon={<Flame className="w-4 h-4 lg:w-6 lg:h-6" />}
          tone="purple"
        />
      </div>

      <ActivityHeatmap />

      <div className="grid grid-cols-1 lg:grid-cols-2 gap-3 md:gap-4 lg:gap-6">
        <ChartCard
          title="Completion Trend"
          subtitle="Share of daily targets met, last 30 days"
        >
          <CompletionTrendChart data={lineChartData} />
        </ChartCard>

        <ChartCard
          title="Habit Performance"
          subtitle="Daily targets met by habit, last 30 days (or since it was created)"
        >
          {barChartData.length > 0 ? (
            <HabitPerformanceChart data={barChartData} />
          ) : (
            <div className="h-52 md:h-75 flex items-center justify-center text-gray-500 dark:text-gray-400">
              <p>No habit data available</p>
            </div>
          )}
        </ChartCard>
      </div>
    </div>
  );
}
