import { Card } from "@/components/ui/Card";

function ProgressCard({ children }: { children: React.ReactNode }) {
  return (
    <Card className="flex-1 p-4 sm:p-5 lg:p-6 hover:shadow-primary-200 hover:dark:shadow-primary-800 hover:shadow-xl transition-shadow duration-500">
      {children}
    </Card>
  );
}

export default ProgressCard;
