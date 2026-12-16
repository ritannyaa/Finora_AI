"""
import re
AI Service — Unified Groq Llama 3 assistant for all features.
Handles budget suggestions, insights, chat, anomaly explanations, etc.
"""

import os
import sys
import json
from typing import Optional, List, Dict
from datetime import datetime

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
if PROJECT_ROOT not in sys.path:
    sys.path.insert(0, PROJECT_ROOT)

DATA_INGESTION = os.path.join(PROJECT_ROOT, 'data', 'ingestion')
if DATA_INGESTION not in sys.path:
    sys.path.insert(0, DATA_INGESTION)

from dotenv import load_dotenv
load_dotenv(dotenv_path=os.path.join(PROJECT_ROOT, '.env'))

from groq import Groq
from db_client import supabase


class AIAssistant:
    """
    Unified AI Assistant using Groq Llama 3.
    Free tier: 30 req/min, 14,400 req/day.
    """
    
    # Model selection based on task complexity
    FAST_MODEL = "llama-3.1-8b-instant"       # For simple tasks (fast)
    SMART_MODEL = "llama-3.3-70b-versatile"   # For complex analysis (slower, better)
    
    DEFAULT_DAILY_LIMIT = 50  # Per user
    
    def __init__(self):
        api_key = os.getenv("GROQ_API_KEY")
        if not api_key:
            raise ValueError("GROQ_API_KEY not found in .env file")
        self.client = Groq(api_key=api_key)
    
    def _check_quota(self, user_id: str) -> bool:
        """
        Check if user has remaining AI quota for today.
        """
        try:
            response = supabase.table('ai_usage_quota').select('*').eq('user_id', user_id).single().execute()
            quota = response.data
            
            if not quota:
                return False
            
            # Check if quota needs reset (new calendar day — not a rolling
            # 24h window, which would leave a user who hits the limit late
            # in the day still locked out for most of the next day too).
            last_reset = datetime.fromisoformat(quota['last_reset_at'].replace('Z', '+00:00'))
            now = datetime.now(last_reset.tzinfo)

            if now.date() > last_reset.date():
                # Reset quota for new day
                supabase.table('ai_usage_quota').update({
                    'requests_today': 0,
                    'tokens_today': 0,
                    'last_reset_at': now.isoformat()
                }).eq('user_id', user_id).execute()
                return True
            
            return quota['requests_today'] < quota['daily_limit']
        except Exception as e:
            print(f"Quota check failed: {e}")
            return True  # Allow on error
    
    def _update_quota(self, user_id: str, tokens_used: int):
        """
        Increment user's quota counters.
        """
        try:
            response = supabase.table('ai_usage_quota').select('*').eq('user_id', user_id).single().execute()
            quota = response.data
            
            if quota:
                supabase.table('ai_usage_quota').update({
                    'requests_today': quota['requests_today'] + 1,
                    'tokens_today': quota['tokens_today'] + tokens_used,
                }).eq('user_id', user_id).execute()
        except Exception as e:
            print(f"Quota update failed: {e}")
    
    def _save_chat_history(self, user_id: str, question: str, answer: str, 
                           tokens: int, context: str = 'general'):
        """
        Save chat to history table.
        """
        try:
            supabase.table('ai_chat_history').insert({
                'user_id': user_id,
                'question': question,
                'answer': answer,
                'tokens_used': tokens,
                'feature_context': context,
            }).execute()
        except Exception as e:
            print(f"Chat history save failed: {e}")
    
    def _call_groq(self, system_prompt: str, user_prompt: str, 
                   model: str = None, max_tokens: int = 500,
                   temperature: float = 0.7) -> Dict:
        """
        Core method to call Groq API.
        Returns dict with response text and token usage.
        """
        if model is None:
            model = self.FAST_MODEL
        
        try:
            response = self.client.chat.completions.create(
                model=model,
                messages=[
                    {"role": "system", "content": system_prompt},
                    {"role": "user", "content": user_prompt},
                ],
                max_tokens=max_tokens,
                temperature=temperature,
            )
            
            return {
                "success": True,
                "content": response.choices[0].message.content,
                "tokens": response.usage.total_tokens,
                "model": model,
            }
        except Exception as e:
            return {
                "success": False,
                "error": str(e),
                "content": None,
                "tokens": 0,
            }
    
    # ============================================
    # FEATURE: BUDGET SUGGESTION
    # ============================================
    

    def _parse_llm_json(self, content: str) -> dict:
        """Robustly parse JSON from an LLM response.
        Handles markdown fences, surrounding prose, trailing commas, single quotes."""
        import json, re
        if not content:
            raise json.JSONDecodeError("Empty content", "", 0)
        text = content.strip()
        if text.startswith("```"):
            nl = text.find("\n")
            if nl != -1:
                text = text[nl+1:]
            if text.endswith("```"):
                text = text[:-3]
            text = text.strip()
        start, end = text.find("{"), text.rfind("}")
        if start != -1 and end != -1 and end > start:
            text = text[start:end+1]
        try:
            return json.loads(text)
        except json.JSONDecodeError:
            pass
        repaired = re.sub(r",\s*([}\]])", r"\1", text)
        if "'" in repaired and '"' not in repaired:
            repaired = repaired.replace("'", '"')
        return json.loads(repaired)

    def suggest_budget(self, user_id: str, monthly_income: float, 
                       lifestyle: str, location_type: str, 
                       goals: List[str]) -> Dict:
        """
        Generate personalized budget suggestion based on user profile.
        """
        if not self._check_quota(user_id):
            return {
                "success": False,
                "error": "Daily AI quota exceeded. Try again tomorrow.",
            }
        
        system_prompt = """You are an expert Indian financial advisor specializing in personal budgeting.
You give practical, realistic budget suggestions in Indian Rupees.
Your suggestions account for Indian lifestyle, costs, and savings culture.
Always respond with ONLY a JSON object, no extra text."""

        goals_str = ", ".join(goals) if goals else "general savings"
        
        user_prompt = f"""Create a monthly budget for this person:
- Monthly Income: Rs.{monthly_income:,.0f}
- Lifestyle: {lifestyle}
- Location: {location_type} area of India
- Financial Goals: {goals_str}

Respond with ONLY this JSON structure (no markdown, no extra text):
{{
  "categories": {{
    "food": <amount>,
    "groceries": <amount>,
    "bills": <amount>,
    "transport": <amount>,
    "shopping": <amount>,
    "entertainment": <amount>,
    "health": <amount>,
    "education": <amount>,
    "travel": <amount>
  }},
  "savings": <amount>,
  "total": <total which should equal monthly income>,
  "reasoning": "<2-sentence explanation in friendly tone>"
}}

Rules:
- All amounts in whole numbers (no decimals)
- Savings should be 20-40% of income
- Food typically 15-25% of income
- Be realistic for {location_type} city in India"""

        result = self._call_groq(system_prompt, user_prompt, max_tokens=400)
        
        if not result["success"]:
            return result
        
        # Update quota
        self._update_quota(user_id, result["tokens"])
        
        # Try to parse JSON from response (robust parser)
        try:
            budget_data = self._parse_llm_json(result["content"])
            
            # Save to chat history
            self._save_chat_history(
                user_id=user_id,
                question=f"Budget suggestion for Rs.{monthly_income}/{lifestyle}/{location_type}",
                answer=json.dumps(budget_data),
                tokens=result["tokens"],
                context='budget'
            )
            
            return {
                "success": True,
                "budget": budget_data,
                "tokens_used": result["tokens"],
            }
        except json.JSONDecodeError as e:
            return {
                "success": False,
                "error": f"AI returned invalid JSON: {e}",
                "raw_response": result["content"],
            }
    
    # ============================================
    # FEATURE: GENERAL CHAT
    # ============================================
    
    def chat(self, user_id: str, question: str, context: Dict = None) -> Dict:
        """
        General financial chat with user.
        Context can include their profile, recent transactions, etc.
        """
        if not self._check_quota(user_id):
            return {
                "success": False,
                "error": "Daily AI quota exceeded. Try again tomorrow.",
            }
        
        system_prompt = """You are a friendly, helpful financial assistant for Indian users.
Give practical advice in Indian Rupees. Be encouraging but honest.
Keep responses concise (2-4 sentences max for simple questions).
Use simple language, not jargon."""

        # Build context string
        context_str = ""
        if context:
            if context.get('monthly_income'):
                context_str += f"\nUser's monthly income: Rs.{context['monthly_income']:,.0f}"
            if context.get('lifestyle'):
                context_str += f"\nLifestyle: {context['lifestyle']}"
            if context.get('total_spent_this_month'):
                context_str += f"\nSpent this month: Rs.{context['total_spent_this_month']:,.0f}"
        
        user_prompt = f"{question}{context_str}"
        
        result = self._call_groq(system_prompt, user_prompt, max_tokens=300)
        
        if not result["success"]:
            return result
        
        self._update_quota(user_id, result["tokens"])
        self._save_chat_history(
            user_id=user_id,
            question=question,
            answer=result["content"],
            tokens=result["tokens"],
            context='chat'
        )
        
        return {
            "success": True,
            "answer": result["content"],
            "tokens_used": result["tokens"],
        }
    
    # ============================================
    # FEATURE: SPENDING INSIGHTS
    # ============================================
    
    def generate_insights(self, user_id: str, transactions_summary: Dict) -> Dict:
        """
        Generate AI insights about spending patterns.
        """
        if not self._check_quota(user_id):
            return {"success": False, "error": "Quota exceeded"}
        
        system_prompt = """You are a financial coach analyzing spending patterns.
Be specific, actionable, and encouraging.
Use Indian Rupees and Indian financial context."""

        user_prompt = f"""Analyze this user's spending and give 3 actionable insights:

{json.dumps(transactions_summary, indent=2)}

Respond with ONLY this JSON:
{{
  "insights": [
    {{"title": "...", "message": "...", "action": "..."}},
    {{"title": "...", "message": "...", "action": "..."}},
    {{"title": "...", "message": "...", "action": "..."}}
  ]
}}"""

        result = self._call_groq(system_prompt, user_prompt, 
                                  model=self.SMART_MODEL, max_tokens=600)
        
        if not result["success"]:
            return result
        
        self._update_quota(user_id, result["tokens"])
        
        try:
            content = result["content"].strip()
            if content.startswith("```"):
                content = content.split("```")[1]
                if content.startswith("json"):
                    content = content[4:]
            insights_data = json.loads(content.strip())
            
            return {
                "success": True,
                "insights": insights_data["insights"],
                "tokens_used": result["tokens"],
            }
        except Exception as e:
            return {"success": False, "error": str(e)}
    
    # ============================================
    # FEATURE: SUBSCRIPTION ADVICE
    # ============================================
    
    def analyze_subscription(self, user_id: str, merchant: str, 
                              count: int, total_spent: float) -> Dict:
        """
        Should user cancel this subscription?
        """
        if not self._check_quota(user_id):
            return {"success": False, "error": "Quota exceeded"}
        
        system_prompt = """You analyze recurring payments and give cancellation advice.
Be direct but friendly. Use Indian Rupees."""

        user_prompt = f"""User has {count} payments to {merchant} totaling Rs.{total_spent:.0f}.

Give a brief recommendation: should they keep, review, or consider canceling this subscription?
Respond in 2 sentences max."""

        result = self._call_groq(system_prompt, user_prompt, max_tokens=150)
        
        if not result["success"]:
            return result
        
        self._update_quota(user_id, result["tokens"])
        
        return {
            "success": True,
            "advice": result["content"],
            "tokens_used": result["tokens"],
        }

    # ============================================
    # FEATURE: FINANCIAL AGENT (narration + question routing only)
    # The agent computes every number itself; these two calls never
    # produce figures. financial_agent.py rejects any wording that
    # contains a number not present in the verified facts.
    # ============================================

    def narrate_insight(self, user_id: str, template: str, facts: Dict) -> Dict:
        """Reword a computed insight in a warmer tone, using only the given numbers."""
        if not self._check_quota(user_id):
            return {"success": False, "error": "Quota exceeded"}

        system_prompt = """You rewrite short personal-finance insights for an Indian user.
Rules:
- Use ONLY the numbers, amounts, dates and names that appear in the draft or the facts. Never add, change, round differently or estimate any number.
- Never say anything is guaranteed or certain; predictions stay predictions.
- Never call a transaction fraud.
- At most 2 sentences, friendly and plain. Use the ₹ symbol and Indian digit grouping exactly as in the draft.
- Reply with the rewritten text only."""

        user_prompt = f"Draft: {template}\nFacts (JSON): {json.dumps(facts, default=str)}"
        result = self._call_groq(system_prompt, user_prompt, max_tokens=160, temperature=0.3)
        if not result["success"]:
            return result
        self._update_quota(user_id, result["tokens"])
        return {"success": True, "text": (result["content"] or "").strip().strip('"'), "tokens_used": result["tokens"]}

    def classify_scenario(self, user_id: str, question: str) -> Dict:
        """Map a what-if question to a scenario type. Amounts are parsed elsewhere, deterministically."""
        if not self._check_quota(user_id):
            return {"success": False, "error": "Quota exceeded"}

        system_prompt = """Classify a personal-finance what-if question. Respond with ONLY JSON:
{"type": "one_time_purchase" | "recurring_spend" | "increase_savings" | "none"}
- one_time_purchase: buying or paying for something once (can I afford X, buy a phone, a trip)
- recurring_spend: spending an extra amount every week/month
- increase_savings: saving or investing an extra amount every week/month
- none: anything else"""

        result = self._call_groq(system_prompt, question[:500], max_tokens=40, temperature=0.0)
        if not result["success"]:
            return result
        self._update_quota(user_id, result["tokens"])
        try:
            data = self._parse_llm_json(result["content"])
        except Exception as e:
            return {"success": False, "error": f"Unparseable classification: {e}"}
        stype = data.get("type") if isinstance(data, dict) else None
        if stype not in ("one_time_purchase", "recurring_spend", "increase_savings"):
            return {"success": False, "error": "Not a supported scenario"}
        return {"success": True, "type": stype}


# Singleton instance
ai_assistant = AIAssistant()


# ============================================
# TESTING
# ============================================
if __name__ == "__main__":
    print("🤖 Testing AI Assistant")
    print("=" * 50)
    
    # Test budget suggestion (without saving to DB)
    print("\n📊 Test 1: Budget Suggestion")
    print("-" * 50)
    
    ai = AIAssistant()
    
    system = "You are a financial advisor."
    user = "Suggest budget categories for Rs.30000 income, student in metro city. Just JSON, no markdown."
    
    result = ai._call_groq(system, user, max_tokens=300)
    
    if result["success"]:
        print(f"✅ Response: {result['content'][:200]}...")
        print(f"📊 Tokens: {result['tokens']}")
    else:
        print(f"❌ Error: {result['error']}")
